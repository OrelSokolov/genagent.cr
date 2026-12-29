module GenAgent
  # Shard version (mirrors shard.yml). Reported to MCP servers as the client
  # version; the host product carries its own VERSION for its upgrader.
  VERSION = "0.1.0"

  # Compile-time OS identity — the single source of truth for "which system
  # is this build for" (crash reports, system prompt). No shell spawn: none
  # is guaranteed to exist on Windows.
  OS_NAME = {% if flag?(:linux) %}
              "Linux"
            {% elsif flag?(:darwin) %}
              "macOS"
            {% elsif flag?(:win32) %}
              "Windows"
            {% else %}
              "Unknown"
            {% end %}
end