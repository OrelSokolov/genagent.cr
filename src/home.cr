require "./home_port"

module GenAgent
  # Single resolution point for the per-user agent data directory — the place
  # config.json, ci.json, sessions, exceptions and caches live.
  #
  # The env var and directory are host-defined via `configure`. Usually this
  # is done by `Brand.configure(name)` from the product name (a host passing
  # "H2Code" gets `H2CODE_HOME` / `.h2code`); a product whose data directory
  # deliberately differs from its name calls `configure` again to override.
  # Shard defaults are `GENAGENT_HOME` / `.genagent`.
  #
  # Resolution order:
  #   1. the configured env var — portable installs, CI, subprocess-based
  #      specs (the env is the only channel a child process can be
  #      redirected through);
  #   2. `fallback` — the spec-suite seam: spec_helper points it at a
  #      per-run temp dir so no spec ever touches the real `~/.<dir>`;
  #   3. `~/.<dir>` via HomePort — the default.
  #
  # Never resolve this path inline at call sites; a dozen copies of the
  # `ENV[...]? || ~/.dir` expression once drifted out of sync with test
  # isolation.
  module Home
    @@env : String = "GENAGENT_HOME"
    @@dir : String = ".genagent"
    @@fallback : String? = nil

    # Host startup seam: which env var and which `~/.<dir>` name this
    # product uses. Call once from the entry point before any path
    # resolution (specs may call it again to re-point the suite).
    def self.configure(env : String, dir : String) : Nil
      @@env = env
      @@dir = dir
    end

    def self.env : String
      @@env
    end

    # The `~/.<dir>` component (no leading slash): path joins that build
    # subdirectories (sessions/, exceptions/, …) from an injected home use
    # this instead of a hardcoded literal.
    def self.dir_name : String
      @@dir
    end

    # Test seam: used only when the configured env var is unset. Nil in
    # production.
    def self.fallback : String?
      @@fallback
    end

    def self.fallback=(path : String?) : Nil
      @@fallback = path
    end

    def self.path : String
      ENV[@@env]? || fallback || File.join(HomePort.home, @@dir)
    end

    # Variant for call sites that received the user's home directory through
    # dependency injection (constructor argument): the env escape hatch
    # still wins, the injected home is the default. The spec-suite
    # `fallback` deliberately does NOT apply — an explicitly injected home
    # is already isolated by whoever injected it.
    def self.path_for(home_dir : String) : String
      ENV[@@env]? || File.join(home_dir, @@dir)
    end
  end
end