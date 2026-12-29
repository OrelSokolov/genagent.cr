require "../spec_helper"
require "../../src/tools/swarm_mode"
require "../../src/loop/agent"

describe GenAgent::Tools::SwarmModeService do
  it "starts inactive and toggles with enter/exit" do
    svc = GenAgent::Tools::SwarmModeService.new
    svc.active?.should be_false
    svc.trigger.should be_nil

    svc.enter(GenAgent::Tools::SwarmTrigger::Manual)
    svc.active?.should be_true
    svc.trigger.should eq(GenAgent::Tools::SwarmTrigger::Manual)

    svc.exit
    svc.active?.should be_false
    svc.trigger.should be_nil
  end

  it "auto-exits task and tool triggers but keeps manual on" do
    task_svc = GenAgent::Tools::SwarmModeService.new
    task_svc.enter(GenAgent::Tools::SwarmTrigger::Task)
    task_svc.auto_exit!.should be_true
    task_svc.active?.should be_false

    tool_svc = GenAgent::Tools::SwarmModeService.new
    tool_svc.enter(GenAgent::Tools::SwarmTrigger::Tool)
    tool_svc.auto_exit!.should be_true
    tool_svc.active?.should be_false

    manual_svc = GenAgent::Tools::SwarmModeService.new
    manual_svc.enter(GenAgent::Tools::SwarmTrigger::Manual)
    manual_svc.auto_exit!.should be_false
    manual_svc.active?.should be_true
  end

  it "auto_exit! is a no-op when inactive" do
    svc = GenAgent::Tools::SwarmModeService.new
    svc.auto_exit!.should be_false
  end
end

describe "swarm mode injection in Loop::Agent" do
  it "injects the enter-reminder while active and auto-exits a task trigger at turn end" do
    provider = GenAgent::LLM::MockProvider.new([
      GenAgent::LLM::MockStep.new(
        parts: [GenAgent::LLM::TextPart.new("ok")] of GenAgent::LLM::MessagePart,
        stop_reason: "end_turn",
        text: "ok",
      ),
    ])
    memory = GenAgent::Context::Memory.new
    tools = GenAgent::Tools::Registry.new
    permission = GenAgent::Permission::Manager.new(GenAgent::Permission::Mode::Yolo)
    agent = GenAgent::Loop::Agent.new(provider, memory, tools, permission)

    svc = GenAgent::Tools::SwarmModeService.new
    GenAgent::Tools::SwarmMode.service = svc
    svc.enter(GenAgent::Tools::SwarmTrigger::Task)

    begin
      agent.run_turn("swarm this", nil) { }
    ensure
      GenAgent::Tools::SwarmMode.service = nil
    end

    # The enter-reminder was injected during the step…
    injected = memory.history.select(&.origin.injection?).map(&.message.text)
    injected.any?(&.includes?("Swarm Mode")).should be_true
    # …and the exit-reminder is left behind after the task-trigger auto-exit.
    injected.any?(&.includes?("Swarm Mode Ended")).should be_true
    # The mode itself is now off.
    svc.active?.should be_false
  end

  it "does not inject a swarm reminder when the mode is off" do
    provider = GenAgent::LLM::MockProvider.new([
      GenAgent::LLM::MockStep.new(
        parts: [GenAgent::LLM::TextPart.new("ok")] of GenAgent::LLM::MessagePart,
        stop_reason: "end_turn",
        text: "ok",
      ),
    ])
    memory = GenAgent::Context::Memory.new
    tools = GenAgent::Tools::Registry.new
    permission = GenAgent::Permission::Manager.new(GenAgent::Permission::Mode::Yolo)
    agent = GenAgent::Loop::Agent.new(provider, memory, tools, permission)

    GenAgent::Tools::SwarmMode.service = GenAgent::Tools::SwarmModeService.new
    begin
      agent.run_turn("plain turn", nil) { }
    ensure
      GenAgent::Tools::SwarmMode.service = nil
    end

    injected = memory.history.select(&.origin.injection?).map(&.message.text)
    injected.any?(&.includes?("Swarm Mode")).should be_false
  end
end
