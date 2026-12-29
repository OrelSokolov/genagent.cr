require "../spec_helper"
require "file_utils"

# Goal driver integration tests: verify run_goal_turn drives continuation
# turns when a goal is active, and stops when the model calls UpdateGoal.
# Uses the offline MockProvider so no network or API key is needed.
describe GenAgent::Loop::Agent do
  it "drives continuation turns until the model marks the goal complete" do
    work_dir = File.join(Dir.tempdir, "genagent-goal-#{Random::Secure.hex(8)}")
    Dir.mkdir_p(work_dir)

    begin
      GenAgent::Tools::Goal.service = GenAgent::Tools::AgentGoalService.new

      # Step 1: model creates the goal (CreateGoal tool call), then ends turn.
      # Step 2 (continuation): model does some work, ends turn.
      # Step 3 (continuation): model calls UpdateGoal(complete), then ends turn.
      provider = GenAgent::LLM::MockProvider.new([
        GenAgent::LLM::MockStep.new(
          parts: [GenAgent::LLM::ToolCallPart.new(
            "gc_1", GenAgent::Tools::Names::CREATE_GOAL,
            %({"objective":"Fix all failing tests","completionCriterion":"crystal spec passes"})
          )] of GenAgent::LLM::MessagePart,
          stop_reason: "tool_use",
        ),
        GenAgent::LLM::MockStep.new(
          parts: [GenAgent::LLM::TextPart.new("Goal created.")] of GenAgent::LLM::MessagePart,
          stop_reason: "end_turn",
          text: "Goal created.",
        ),
        GenAgent::LLM::MockStep.new(
          parts: [GenAgent::LLM::TextPart.new("Working on the tests...")] of GenAgent::LLM::MessagePart,
          stop_reason: "end_turn",
          text: "Working on the tests...",
        ),
        GenAgent::LLM::MockStep.new(
          parts: [GenAgent::LLM::ToolCallPart.new(
            "ug_1", GenAgent::Tools::Names::UPDATE_GOAL, %({"status":"complete"})
          )] of GenAgent::LLM::MessagePart,
          stop_reason: "tool_use",
        ),
        # After the tool result is returned, the model ends the turn.
        GenAgent::LLM::MockStep.new(
          parts: [GenAgent::LLM::TextPart.new("All done.")] of GenAgent::LLM::MessagePart,
          stop_reason: "end_turn",
          text: "All done.",
        ),
      ])

      memory = GenAgent::Context::Memory.new
      memory.max_context_tokens = 131_072
      tools = GenAgent::Tools::Registry.new
      tools.register(GenAgent::Tools::CreateGoal.new)
      tools.register(GenAgent::Tools::GetGoal.new)
      tools.register(GenAgent::Tools::UpdateGoal.new)
      tools.register(GenAgent::Tools::SetGoalBudget.new)

      permission = GenAgent::Permission::Manager.new(GenAgent::Permission::Mode::Yolo)
      agent = GenAgent::Loop::Agent.new(provider, memory, tools, permission)

      events = [] of GenAgent::Loop::Event
      agent.run_goal_turn("Fix all failing tests", nil) { |e| events << e }

      # After completion, the goal record is cleared.
      (GenAgent::Tools::Goal.service || raise "Goal.service not initialized").get_goal.should be_nil

      # Three turns ran: initial + 2 continuations.
      turn_ends = events.count { |e| e.type.turn_end? }
      turn_ends.should eq(3)
    ensure
      GenAgent::Tools::Goal.service = nil
      FileUtils.rm_rf(work_dir) if work_dir
    end
  end

  it "blocks the goal when a turn budget is reached" do
    work_dir = File.join(Dir.tempdir, "genagent-goal-budget-#{Random::Secure.hex(8)}")
    Dir.mkdir_p(work_dir)

    begin
      service = GenAgent::Tools::AgentGoalService.new
      GenAgent::Tools::Goal.service = service

      # Step 1: CreateGoal + SetGoalBudget(turns=1).
      provider = GenAgent::LLM::MockProvider.new([
        GenAgent::LLM::MockStep.new(
          parts: [
            GenAgent::LLM::ToolCallPart.new(
              "gc_1", GenAgent::Tools::Names::CREATE_GOAL,
              %({"objective":"Small task"})
            ),
            GenAgent::LLM::ToolCallPart.new(
              "sb_1", GenAgent::Tools::Names::SET_GOAL_BUDGET, %({"value":1,"unit":"turns"})
            ),
          ] of GenAgent::LLM::MessagePart,
          stop_reason: "tool_use",
        ),
        # Step 2: continuation — model does work, doesn't call UpdateGoal.
        GenAgent::LLM::MockStep.new(
          parts: [GenAgent::LLM::TextPart.new("Doing work...")] of GenAgent::LLM::MessagePart,
          stop_reason: "end_turn",
          text: "Doing work...",
        ),
      ])

      memory = GenAgent::Context::Memory.new
      memory.max_context_tokens = 131_072
      tools = GenAgent::Tools::Registry.new
      tools.register(GenAgent::Tools::CreateGoal.new)
      tools.register(GenAgent::Tools::GetGoal.new)
      tools.register(GenAgent::Tools::UpdateGoal.new)
      tools.register(GenAgent::Tools::SetGoalBudget.new)

      permission = GenAgent::Permission::Manager.new(GenAgent::Permission::Mode::Yolo)
      agent = GenAgent::Loop::Agent.new(provider, memory, tools, permission)

      events = [] of GenAgent::Loop::Event
      agent.run_goal_turn("do it", nil) { |e| events << e }

      goal = service.get_goal
      goal.should_not be_nil
      if g = goal
        g.status.blocked?.should be_true
        (g.terminal_reason || "").should contain("budget")
      end
    ensure
      GenAgent::Tools::Goal.service = nil
      FileUtils.rm_rf(work_dir) if work_dir
    end
  end
end
