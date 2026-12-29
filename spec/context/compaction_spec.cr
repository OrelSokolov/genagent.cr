require "../spec_helper"
require "../../src/context/compaction"

private def make_summary_provider(text : String)
  step = GenAgent::LLM::MockStep.new(
    parts: [GenAgent::LLM::TextPart.new(text)] of GenAgent::LLM::MessagePart,
    stop_reason: "end_turn",
    text: text,
  )
  GenAgent::LLM::MockProvider.new([step])
end

# A provider that records every request it receives and replays a scripted
# list of outcomes: either an exception to raise or a summary text to return.
private class ScriptedProvider < GenAgent::LLM::Provider
  getter requests : Array(Array(GenAgent::LLM::Message)) = [] of Array(GenAgent::LLM::Message)
  @outcomes : Array(Exception | String)

  def initialize(outcomes : Array(Exception | String))
    @outcomes = outcomes.map { |o| o.as(Exception | String) }
  end

  def name : String
    "scripted"
  end

  def model_name : String
    "scripted"
  end

  def fetch_models : Array(String)
    [] of String
  end

  def chat(messages : Array(GenAgent::LLM::Message), tools : Array(GenAgent::LLM::ToolDefinition)?,
           system_prompt : String? = nil,
           aborted : -> Bool = -> { false },
           &_block : GenAgent::LLM::MessagePart ->) : GenAgent::LLM::StepResult
    @requests << messages
    outcome = @outcomes.shift
    raise outcome.as(Exception) if outcome.is_a?(Exception)
    text = outcome.as(String)
    GenAgent::LLM::StepResult.new(
      stop_reason: "end_turn",
      text: text,
      thinking: "",
      tool_calls: [] of GenAgent::LLM::ToolCall,
      usage: GenAgent::LLM::Usage.new,
    )
  end
end

private def zai_overflow_error : GenAgent::LLM::ApiError
  GenAgent::LLM::ApiError.new(400,
    "Chat API error 400: The messages parameter is illegal. Please check the documentation.",
    retryable: false)
end

describe GenAgent::Context::Compaction do
  it "summarizes and applies the compaction" do
    memory = GenAgent::Context::Memory.new
    memory.add_user("first message")
    memory.add_assistant("first reply")
    memory.add_user("second message")
    memory.add_assistant("second reply")

    provider = make_summary_provider("Summary of the conversation.")
    compactor = GenAgent::Context::Compaction.new(provider, memory, kept_count: 2)

    result = compactor.compact { }

    result.completed?.should be_true
    result.summary.should eq("Summary of the conversation.")
    # Kept the last 2 messages + the summary message itself.
    memory.history.size.should eq(3)
    result.messages_after.should eq(2)
  end

  it "sends the history as a message list plus a trailing instruction, not one blob" do
    memory = GenAgent::Context::Memory.new
    memory.add_user("first message")
    memory.add_assistant("first reply")

    provider = ScriptedProvider.new(["Summary."])
    compactor = GenAgent::Context::Compaction.new(provider, memory, kept_count: 1)

    compactor.compact { }

    request = provider.requests.first
    request.map(&.role).should eq(["user", "assistant", "user"])
    request[0].text.should eq("first message")
    request[1].text.should eq("first reply")
    request.last.text.should contain("handoff note")
  end

  it "excludes injection-origin messages from the summarizer input" do
    memory = GenAgent::Context::Memory.new
    memory.add_user("real question")
    memory.add_injection("[step reminder]")
    memory.add_assistant("answer")

    provider = ScriptedProvider.new(["Summary."])
    compactor = GenAgent::Context::Compaction.new(provider, memory, kept_count: 1)

    compactor.compact { }

    request = provider.requests.first
    request.map(&.role).should eq(["user", "assistant", "user"])
    request.none?(&.text.includes?("step reminder")).should be_true
  end

  it "synthesizes missing tool results and drops orphan tool results" do
    projected = GenAgent::Context::Compaction.project([
      GenAgent::LLM::Message.user("run tools"),
      GenAgent::LLM::Message.assistant("", tool_calls: [
        GenAgent::LLM::ToolCall.new("call_1", GenAgent::LLM::ToolCallFunction.new("bash", "{}")),
        GenAgent::LLM::ToolCall.new("call_2", GenAgent::LLM::ToolCallFunction.new("read", "{}")),
      ]),
      GenAgent::LLM::Message.tool("out 1", "call_1"),
      # Orphan: no assistant message ever made this call.
      GenAgent::LLM::Message.tool("stray", "call_unknown"),
    ])

    roles = projected.map(&.role)
    # user, assistant, then both tool results (the synthesized one for the
    # unanswered call_2 lands directly after the assistant, before the real
    # call_1 result); the orphan is dropped.
    roles.should eq(["user", "assistant", "tool", "tool"])
    tool_ids = projected.select(&.role.==("tool")).compact_map(&.tool_call_id).sort!
    tool_ids.should eq(["call_1", "call_2"])
    synthesized = projected.find!(&.text.includes?("unavailable"))
    synthesized.tool_call_id.should eq("call_2")
    projected.none?(&.text.includes?("stray")).should be_true
  end

  it "never leaves the kept tail starting with orphan tool results" do
    memory = GenAgent::Context::Memory.new
    memory.add_user("run the tool")
    memory.add_assistant("", tool_calls: [
      GenAgent::LLM::ToolCall.new("call_1", GenAgent::LLM::ToolCallFunction.new("bash", "{}")),
    ])
    memory.add_tool_result("call_1", "tool output")
    memory.add_user("what did it say?")
    memory.add_assistant("it said hi")

    provider = ScriptedProvider.new(["Summary."])
    # The 3-message cut lands inside the tool exchange: the assistant call
    # owning call_1 stays outside the kept window.
    compactor = GenAgent::Context::Compaction.new(provider, memory, kept_count: 3)

    compactor.compact { }

    roles = memory.history.map(&.message.role)
    roles.should eq(["system", "user", "assistant"])
    # The stored history is directly wire-valid: no orphan tool results for
    # the send path (which does not project) to trip over.
    GenAgent::Context::Compaction.project(memory.messages).map(&.role).should eq(roles)
  end

  it "shrinks the history and retries when the summarizer request overflows" do
    memory = GenAgent::Context::Memory.new
    20.times do |i|
      memory.add_user("question number #{i} with some padding text to give it tokens")
      memory.add_assistant("answer number #{i} with some padding text to give it tokens")
    end
    # Small window so the request estimate crosses the recovery ratio gate.
    memory.max_context_tokens = 1000

    provider = ScriptedProvider.new([zai_overflow_error, zai_overflow_error, "Shrunk summary."])
    compactor = GenAgent::Context::Compaction.new(provider, memory, kept_count: 2)

    result = compactor.compact { }

    result.completed?.should be_true
    result.summary.should eq("Shrunk summary.")
    result.dropped_count.should be > 0
    provider.requests.size.should eq(3)
    # Each overflow retry sent a strictly smaller prefix of the history.
    provider.requests[1].size.should be < provider.requests[0].size
    provider.requests[2].size.should be < provider.requests[1].size
    # Shrunk requests still end with the instruction and never start on a tool result.
    provider.requests.each do |request|
      request.last.text.should contain("handoff note")
      request.first.role.should_not eq("tool")
    end
  end

  it "uses the provider usage figure as overflow evidence when the local estimate undercounts" do
    memory = GenAgent::Context::Memory.new
    memory.max_context_tokens = 100_000
    4.times do |i|
      memory.add_user("question #{i}")
      memory.add_assistant("answer #{i}")
    end
    # Local estimate of this tiny history is far below the 50% gate, but the
    # provider's usage says the live context was near the window — the Z.AI
    # 400 is an input overflow all the same.
    memory.update_token_count_from_usage(95_000, 0)

    provider = ScriptedProvider.new([zai_overflow_error, "Recovered summary."])
    compactor = GenAgent::Context::Compaction.new(provider, memory, kept_count: 2)

    result = compactor.compact { }

    result.completed?.should be_true
    result.summary.should eq("Recovered summary.")
    result.dropped_count.should be > 0
    provider.requests[1].size.should be < provider.requests[0].size
  end

  it "hard-truncates history when the input rejection persists past the shrink budget" do
    memory = GenAgent::Context::Memory.new
    memory.max_context_tokens = 1000
    20.times do |i|
      memory.add_user("question number #{i} with some padding text to give it tokens")
      memory.add_assistant("answer number #{i} with some padding text to give it tokens")
    end

    # Every summarizer attempt — the initial one and the shrink retries — is
    # rejected as oversized input; the last-resort truncation must kick in
    # instead of retaining the unusable full history.
    provider = ScriptedProvider.new([zai_overflow_error] * 5)
    compactor = GenAgent::Context::Compaction.new(provider, memory, kept_count: 2)

    result = compactor.compact { }

    result.completed?.should be_true
    result.dropped_count.should be > 0
    memory.history.size.should be < 41 # 40 messages + summary marker if retained
    memory.history.first.message.text.should contain("truncated without a summary")
  end

  it "does not treat a small-request 400 as overflow" do
    memory = GenAgent::Context::Memory.new
    memory.add_user("hello")
    memory.max_context_tokens = 1_000_000

    provider = ScriptedProvider.new([zai_overflow_error])
    compactor = GenAgent::Context::Compaction.new(provider, memory, kept_count: 1)

    result = compactor.compact { }

    result.failed?.should be_true
    provider.requests.size.should eq(1)
    memory.history.size.should eq(2) # full history retained + failure summary
  end

  it "retains full history on provider failure" do
    memory = GenAgent::Context::Memory.new
    memory.add_user("hello")

    failing = FailingProvider.new
    compactor = GenAgent::Context::Compaction.new(failing, memory, kept_count: 2)

    result = compactor.compact { }

    result.failed?.should be_true
    # Full history retained (1) + the failure summary message = 2.
    memory.history.size.should eq(2)
  end

  it "drops the oldest message and retries on an empty summary" do
    memory = GenAgent::Context::Memory.new
    memory.add_user("first")
    memory.add_assistant("first reply")
    memory.add_user("second")

    provider = ScriptedProvider.new(["", "Retry summary."])
    compactor = GenAgent::Context::Compaction.new(provider, memory, kept_count: 1)

    result = compactor.compact { }

    result.completed?.should be_true
    result.summary.should eq("Retry summary.")
    result.dropped_count.should eq(1)
    provider.requests[1].size.should be < provider.requests[0].size
  end

  it "reports token reduction when tokens decrease" do
    memory = GenAgent::Context::Memory.new
    memory.add_user("a somewhat longer message here")
    memory.add_assistant("a reply that is also reasonably long")

    provider = make_summary_provider("Short summary.")
    compactor = GenAgent::Context::Compaction.new(provider, memory, kept_count: 1)

    result = compactor.compact { }

    result.tokens_after.should be <= result.tokens_before
  end

  describe ".compact_simple" do
    it "starts a new chat whose first message dumps the dialogue, dropping thinking, tool calls and results" do
      memory = GenAgent::Context::Memory.new
      memory.add_user("please run the tool")
      memory.add_assistant_parts([
        GenAgent::LLM::ThinkContent.new("long reasoning about the tool call"),
        GenAgent::LLM::TextContent.new("running it now"),
      ] of GenAgent::LLM::ContentPart, [GenAgent::LLM::ToolCall.new("c1", GenAgent::LLM::ToolCallFunction.new("bash", "{}"))])
      memory.add_tool_result("c1", "tool output")
      memory.add_assistant_parts([GenAgent::LLM::ThinkContent.new("only thinking, no answer")] of GenAgent::LLM::ContentPart)
      memory.add_injection("[step reminder]")
      memory.add_assistant("final answer")

      result = GenAgent::Context::Compaction.compact_simple(memory)

      result.completed?.should be_true
      result.messages_before.should eq(6)
      # The whole dialogue is folded into a single user message.
      result.messages_after.should eq(1)
      memory.history.size.should eq(1)
      dump = memory.history.first
      dump.message.role.should eq("user")
      text = dump.message.text
      text.should contain("user: please run the tool")
      text.should contain("assistant: running it now")
      text.should contain("assistant: final answer")
      # Thinking, tool activity and injections are gone entirely.
      text.should_not contain("long reasoning")
      text.should_not contain("only thinking")
      text.should_not contain("tool output")
      text.should_not contain("[step reminder]")
      dump.message.content.none?(GenAgent::LLM::ThinkContent).should be_true
      dump.message.tool_calls.should be_nil
      # The continuation prompt closes the dump as the operative request.
      text.should contain("Please continue")
    end

    it "clamps the dump to the most recent dialogue when it still fills the window" do
      memory = GenAgent::Context::Memory.new
      20.times do |i|
        memory.add_user("question number #{i} with plenty of padding text so it costs many tokens")
        memory.add_assistant("answer number #{i} with plenty of padding text so it costs many tokens")
      end
      # Small window: the stripped dialogue (~200 messages-worth of tokens)
      # still crosses the clamp trigger.
      memory.max_context_tokens = 400

      result = GenAgent::Context::Compaction.compact_simple(memory)

      result.completed?.should be_true
      result.dropped_count.should be > 0
      result.messages_after.should eq(1)
      estimate = GenAgent::LLM::TokenCounter.estimate(memory.messages)
      estimate.should be < 400
      # The clamp keeps the tail: the newest exchange survives in the dump.
      memory.history.last.message.text.should contain("answer number 19")
    end

    it "always keeps at least the latest message in the dump" do
      memory = GenAgent::Context::Memory.new
      memory.add_user("#{"x" * 4000}")
      memory.add_user("tiny follow-up")
      memory.max_context_tokens = 10

      GenAgent::Context::Compaction.compact_simple(memory)

      memory.history.size.should eq(1)
      memory.history.last.message.text.should contain("tiny follow-up")
      memory.history.last.message.text.should contain("Please continue")
    end

    it "caps the dump at the absolute token limit even when the window is large" do
      memory = GenAgent::Context::Memory.new
      40.times do |i|
        memory.add_user("#{"a" * 5000} request #{i}")
        memory.add_assistant("#{"b" * 5000} answer #{i}")
      end
      # ~100k tokens of dialogue; 25% of a 262k window would allow 65k,
      # but the absolute cap holds it at 50k.
      memory.max_context_tokens = 262_144

      result = GenAgent::Context::Compaction.compact_simple(memory)

      result.completed?.should be_true
      result.dropped_count.should be > 0
      estimate = GenAgent::LLM::TokenCounter.estimate(memory.messages)
      estimate.should be <= 50_000 + 200 # + note and continuation prompt
      # The recent tail survives the cut.
      memory.history.last.message.text.should contain("answer 39")
    end
  end

  describe ".strip_to_dialogue" do
    it "preserves user content parts verbatim" do
      parts = [GenAgent::LLM::TextContent.new("look at this")] of GenAgent::LLM::ContentPart
      parts << GenAgent::LLM::TextContent.new("[inline image]")
      cm = GenAgent::Context::ContextMessage.new(GenAgent::LLM::Message.user(parts))

      stripped = GenAgent::Context::Compaction.strip_to_dialogue([cm])

      stripped.size.should eq(1)
      stripped.first.message.content.size.should eq(2)
    end
  end

  describe ".take_recent_within_token_budget" do
    it "keeps the most recent messages that fit and never returns a tool-first slice" do
      cms = [
        GenAgent::Context::ContextMessage.new(GenAgent::LLM::Message.user("0123456789" * 10)),
        GenAgent::Context::ContextMessage.new(GenAgent::LLM::Message.tool("out", "c1")),
        GenAgent::Context::ContextMessage.new(GenAgent::LLM::Message.user("short")),
      ]
      kept = GenAgent::Context::Compaction.take_recent_within_token_budget(cms, 10)
      kept.size.should eq(1)
      kept.first.message.text.should eq("short")
    end
  end

  describe ".input_rejection?" do
    it "matches 413 and input-blaming 400s regardless of request size" do
      overflow_413 = GenAgent::LLM::ApiError.new(413, "Chat API error 413: too large")
      GenAgent::Context::Compaction.input_rejection?(overflow_413).should be_true
      GenAgent::Context::Compaction.input_rejection?(zai_overflow_error).should be_true
      other_400 = GenAgent::LLM::ApiError.new(400, "Chat API error 400: invalid model id", retryable: false)
      GenAgent::Context::Compaction.input_rejection?(other_400).should be_false
      rate_limited = GenAgent::LLM::ApiError.new(429, "Chat API error 429: rate limited")
      GenAgent::Context::Compaction.input_rejection?(rate_limited).should be_false
    end
  end

  describe ".overflow_error?" do
    it "classifies 413 and Z.AI-style oversized-input 400s" do
      overflow_413 = GenAgent::LLM::ApiError.new(413, "Chat API error 413: too large")
      GenAgent::Context::Compaction.overflow_error?(overflow_413, 600, 1000).should be_true
      # Estimate below the recovery ratio: shrinking cannot be the fix.
      GenAgent::Context::Compaction.overflow_error?(overflow_413, 400, 1000).should be_false
      # 400 with a matching body and a near-full request.
      GenAgent::Context::Compaction.overflow_error?(zai_overflow_error, 900, 1000).should be_true
      # 400 that does not blame the input (e.g. invalid model).
      other_400 = GenAgent::LLM::ApiError.new(400, "Chat API error 400: invalid model id", retryable: false)
      GenAgent::Context::Compaction.overflow_error?(other_400, 900, 1000).should be_false
    end
  end
end

private class FailingProvider < GenAgent::LLM::Provider
  def name : String
    "failing"
  end

  def model_name : String
    "failing"
  end

  def fetch_models : Array(String)
    [] of String
  end

  def chat(messages : Array(GenAgent::LLM::Message), tools : Array(GenAgent::LLM::ToolDefinition)?,
           system_prompt : String? = nil,
           aborted : -> Bool = -> { false },
           &_block : GenAgent::LLM::MessagePart ->) : GenAgent::LLM::StepResult
    raise "provider down"
  end
end
