require "../spec_helper"
require "../../src/tools/select_tools"

describe GenAgent::Tools::SelectTools do
  before_each do
    GenAgent::Tools::ToolSelect.service = GenAgent::Tools::InMemoryToolSelectService.new(
      loadable: ["a", "b", "c"],
      active: ["c"]
    )
  end
  after_each do
    GenAgent::Tools::ToolSelect.service = nil
  end

  it "exposes snake_case JS-name and identical schema" do
    tool = GenAgent::Tools::SelectTools.new
    tool.name.should eq(GenAgent::Tools::Names::SELECT_TOOLS)
    props = tool.parameters["properties"].as_h
    props.has_key?("names").should be_true
    tool.parameters["required"].as_a.map(&.as_s).should eq(["names"])
    tool.parameters["additionalProperties"].as_bool.should be_false
  end

  it "loads requested tools and reports already-available" do
    tool = GenAgent::Tools::SelectTools.new
    result = tool.execute(JSON.parse(%({ "names": ["a", "b", "c"] })))
    result.is_error?.should be_false
    result.content.should contain("Loaded: a, b")
    result.content.should contain("Already available: c")
  end

  it "reports unknown tools" do
    tool = GenAgent::Tools::SelectTools.new
    result = tool.execute(JSON.parse(%({ "names": ["x", "y"] })))
    result.is_error?.should be_true
    result.content.should contain("Unknown tool: x.")
    result.content.should contain("Unknown tool: y.")
    result.content.should contain("Pick from the latest announced tools list")
  end

  it "partial case: mixed load + already-available + unknown" do
    tool = GenAgent::Tools::SelectTools.new
    result = tool.execute(JSON.parse(%({ "names": ["a", "c", "z"] })))
    result.is_error?.should be_false
    result.content.should contain("Loaded: a")
    result.content.should contain("Already available: c")
    result.content.should contain("Unknown tool: z.")
  end

  it "is_error true when only unknown" do
    tool = GenAgent::Tools::SelectTools.new
    result = tool.execute(JSON.parse(%({ "names": ["unknown_tool"] })))
    result.is_error?.should be_true
  end

  it "is_error false when at least one loaded or already-available" do
    tool = GenAgent::Tools::SelectTools.new
    result = tool.execute(JSON.parse(%({ "names": ["a"] })))
    result.is_error?.should be_false
  end

  it "rejects empty names array" do
    tool = GenAgent::Tools::SelectTools.new
    result = tool.execute(JSON.parse(%({ "names": [] })))
    result.is_error?.should be_true
    result.content.should contain("must be a non-empty array")
  end

  it "rejects missing names field" do
    tool = GenAgent::Tools::SelectTools.new
    result = tool.execute(JSON.parse(%({})))
    result.is_error?.should be_true
    result.content.should contain("must be a non-empty array")
  end

  it "filters out empty strings in names" do
    tool = GenAgent::Tools::SelectTools.new
    result = tool.execute(JSON.parse(%({ "names": ["", "a"] })))
    result.is_error?.should be_false
    result.content.should contain("Loaded: a")
  end

  it "refuses when disabled" do
    service = GenAgent::Tools::ToolSelect.service.as(GenAgent::Tools::InMemoryToolSelectService)
    service.disable!
    tool = GenAgent::Tools::SelectTools.new
    result = tool.execute(JSON.parse(%({ "names": ["a"] })))
    result.is_error?.should be_true
    result.content.should contain("not available for the current model")
  end

  it "fails when no service is registered" do
    GenAgent::Tools::ToolSelect.service = nil
    tool = GenAgent::Tools::SelectTools.new
    result = tool.execute(JSON.parse(%({ "names": ["a"] })))
    result.is_error?.should be_true
    result.content.should contain("not initialized")
  end

  it "marks tools as active after successful load" do
    tool = GenAgent::Tools::SelectTools.new
    tool.execute(JSON.parse(%({ "names": ["a"] })))
    # Second call — a should now be already_available.
    result = tool.execute(JSON.parse(%({ "names": ["a"] })))
    result.content.should contain("Already available: a")
    result.content.should_not contain("Loaded: a")
  end
end

describe GenAgent::Tools::AgentToolSelectService do
  it "drops unloaded MCP tools from the provider-visible tools list when enabled" do
    registry = GenAgent::Tools::Registry.new
    registry.register(GenAgent::Tools::Read.new("/tmp"))
    registry.register(FakeMcpTool.new("mcp__github__create_issue"))
    svc = GenAgent::Tools::AgentToolSelectService.new(registry, true)

    defs = [mcp_def("mcp__github__create_issue"), mcp_def("Read")]
    shaped = svc.shape_tools(defs)
    shaped.map(&.name).should eq(["Read"])

    svc.load(["mcp__github__create_issue"])
    shaped = svc.shape_tools(defs)
    shaped.map(&.name).should contain("mcp__github__create_issue")
  end

  it "passes all definitions through when disabled" do
    registry = GenAgent::Tools::Registry.new
    svc = GenAgent::Tools::AgentToolSelectService.new(registry, false)
    defs = [mcp_def("mcp__github__create_issue"), mcp_def("Read")]
    svc.shape_tools(defs).map(&.name).should eq(["mcp__github__create_issue", "Read"])
    svc.announcement(defs).should be_nil
  end

  it "announces loadable (not yet loaded) MCP tools" do
    registry = GenAgent::Tools::Registry.new
    registry.register(FakeMcpTool.new("mcp__a__tool"))
    registry.register(FakeMcpTool.new("mcp__b__tool"))
    svc = GenAgent::Tools::AgentToolSelectService.new(registry, true)

    defs = [mcp_def("mcp__b__tool"), mcp_def("mcp__a__tool"), mcp_def("Read")]
    ann = svc.announcement(defs).not_nil!
    ann.should contain("<tools_loadable>")
    ann.should contain("mcp__a__tool")
    ann.should contain("mcp__b__tool")
    # Sorted: a before b.
    (ann.index!("mcp__a__tool") < ann.index!("mcp__b__tool")).should be_true

    svc.load(["mcp__a__tool"])
    ann2 = svc.announcement(defs).not_nil!
    ann2.should contain("mcp__b__tool")
    ann2.should_not contain("mcp__a__tool")
  end

  it "returns no announcement when everything is loaded" do
    registry = GenAgent::Tools::Registry.new
    svc = GenAgent::Tools::AgentToolSelectService.new(registry, true)
    svc.announcement([mcp_def("Read")]).should be_nil
    svc.announcement([] of GenAgent::LLM::ToolDefinition).should be_nil
  end

  it "classifies load against the registry's MCP tools" do
    registry = GenAgent::Tools::Registry.new
    registry.register(FakeMcpTool.new("mcp__srv__tool"))
    svc = GenAgent::Tools::AgentToolSelectService.new(registry, true)

    result = svc.load(["mcp__srv__tool", "Read"])
    result.to_load.should eq(["mcp__srv__tool"])
    result.unknown.should eq(["Read"])

    result = svc.load(["mcp__srv__tool"])
    result.already_available.should eq(["mcp__srv__tool"])
  end
end

# Minimal registry entry with an MCP-style name for service tests.
class FakeMcpTool < GenAgent::Tools::Tool
  def initialize(@n : String)
  end

  def name : String
    @n
  end

  def description : String
    "fake"
  end

  def parameters : JSON::Any
    JSON.parse(%({"type":"object"}))
  end

  def execute(input : JSON::Any) : GenAgent::Tools::ToolResult
    GenAgent::Tools::ToolResult.success("ok")
  end
end

def mcp_def(name : String) : GenAgent::LLM::ToolDefinition
  GenAgent::LLM::ToolDefinition.new(
    GenAgent::LLM::ToolFunction.new(name, "test", JSON.parse(%({"type":"object"}))))
end
