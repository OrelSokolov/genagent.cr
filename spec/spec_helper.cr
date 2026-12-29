require "spec"
require "json"
require "http/client"
require "file_utils"

require "../src/brand"
require "../src/config/config"
require "../src/context/budget"
require "../src/context/compaction"
require "../src/context/memory"
require "../src/context/overflow"
require "../src/context/undo"
require "../src/duration_format"
require "../src/exception_handler"
require "../src/home"
require "../src/home_port"
require "../src/hooks/engine"
require "../src/i18n/i18n"
require "../src/llm/basalt_provider"
require "../src/llm/cerebras_provider"
require "../src/llm/deepseek_provider"
require "../src/llm/fireworks_provider"
require "../src/llm/groq_provider"
require "../src/llm/http_transport"
require "../src/llm/lmstudio_provider"
require "../src/llm/maya_provider"
require "../src/llm/mock_provider"
require "../src/llm/moonshot_provider"
require "../src/llm/ollama_provider"
require "../src/llm/openai_chat_provider"
require "../src/llm/openrouter_provider"
require "../src/llm/provider"
require "../src/llm/strata_provider"
require "../src/llm/together_provider"
require "../src/llm/token_counter"
require "../src/llm/types"
require "../src/llm/xai_provider"
require "../src/llm/zai_provider"
require "../src/loop/abort"
require "../src/loop/agent"
require "../src/loop/dedup"
require "../src/loop/events"
require "../src/loop/network_monitor"
require "../src/loop/subagent_agent_runner"
require "../src/loop/subagent_registry"
require "../src/loop/subagent_swarm_runner"
require "../src/loop/tool_batch"
require "../src/mcp/client"
require "../src/mcp/config"
require "../src/mcp/http_transport"
require "../src/mcp/jsonrpc"
require "../src/mcp/manager"
require "../src/mcp/oauth"
require "../src/mcp/proxy_tool"
require "../src/mcp/tool_naming"
require "../src/mcp/transport"
require "../src/mcp/types"
require "../src/notify/config"
require "../src/permission/danger"
require "../src/permission/manager"
require "../src/permission/policies"
require "../src/process_port"
require "../src/profiled_memory"
require "../src/prompt/agents_md"
require "../src/prompt/system_prompt"
require "../src/prompt/template"
require "../src/sandbox"
require "../src/session/cleanup"
require "../src/session/index"
require "../src/session/lifecycle"
require "../src/session/store"
require "../src/shell_port"
require "../src/sync"
require "../src/tools/agent"
require "../src/tools/agent_swarm"
require "../src/tools/apply_patch"
require "../src/tools/ask_user_question"
require "../src/tools/bash"
require "../src/tools/ci"
require "../src/tools/cron"
require "../src/tools/curr_time"
require "../src/tools/edit"
require "../src/tools/fetch_url"
require "../src/tools/get_context_remaining"
require "../src/tools/glob"
require "../src/tools/goal"
require "../src/tools/grep"
require "../src/tools/interactive_shell"
require "../src/tools/line_endings"
require "../src/tools/path_access"
require "../src/tools/plan_mode"
require "../src/tools/read"
require "../src/tools/read_media"
require "../src/tools/registry"
require "../src/tools/run_rg"
require "../src/tools/select_tools"
require "../src/tools/sensitive"
require "../src/tools/skill"
require "../src/tools/task"
require "../src/tools/todo_list"
require "../src/tools/tool"
require "../src/tools/wait_for_ci"
require "../src/tools/web_search"
require "../src/tools/write"
require "../src/tools/zai_vision"
require "../src/version_compare"
require "../src/worktree"

# Isolate the whole spec run from the developer's real ~/.genagent: any code
# path that resolves the default agent home (config.json writes, exception
# reports, caches) lands in a per-run temp dir instead. Per-spec
# `ENV["GENAGENT_HOME"]` still wins — see GenAgent::Home.path resolution
# order.
spec_agent_home = File.join(Dir.tempdir, "genagent-spec-home-#{Random::Secure.hex(6)}")
Dir.mkdir_p(spec_agent_home)
GenAgent::Home.fallback = spec_agent_home

# Initialize i18n so specs that exercise translated strings resolve keys
# instead of getting the raw key back.
GenAgent::I18n.init("en")
at_exit do
  FileUtils.rm_r(spec_agent_home) if Dir.exists?(spec_agent_home)
rescue
  # Best-effort cleanup.
end

# Create a temp directory and yield it, cleaning up after the block. Used by
# specs that need an isolated filesystem.
def with_tmpdir(&)
  dir = File.join(Dir.tempdir, "genagent-spec-#{Random::Secure.hex(6)}")
  Dir.mkdir_p(dir)
  begin
    yield dir
  ensure
    FileUtils.rm_r(dir) if Dir.exists?(dir)
  end
end
