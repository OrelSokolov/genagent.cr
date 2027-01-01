require "../spec_helper"

describe GenAgent::Prompt::AgentsMd do
  describe ".size_warning" do
    it "is nil when the merged content fits the token budget" do
      GenAgent::Prompt::AgentsMd.size_warning("a" * 40_000).should be_nil
    end

    it "returns a red error past 50k estimated tokens" do
      warning = GenAgent::Prompt::AgentsMd.size_warning("a" * 220_000)

      warning.should_not be_nil
      if message = warning
        message.should start_with("\e[31m")
        message.should contain("AGENTS.md exceeds 50k tokens")
        message.should contain("compress it")
        message.should contain("system prompt")
      end
    end
  end
end
