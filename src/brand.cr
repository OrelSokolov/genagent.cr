require "./home"

module GenAgent
  # Host-configurable agent identity. The name the host passes at startup is
  # the single argument everything brand-scoped derives from:
  #
  #   * `product_name` — how the agent identifies itself in prompts and tool
  #     descriptions;
  #   * `slug` / `env_prefix` — identifier forms of the name ("H2Code" ->
  #     "h2code" / "H2CODE"): env-var namespace, git branch / remote
  #     prefixes of fork sandboxes, User-Agent, XML tag names;
  #   * the data home — `Home` is pointed at `<PREFIX>_HOME` / `~/.<slug>`.
  #
  # The shard default is neutral so downstream products never inherit another
  # brand by accident.
  module Brand
    @@product_name : String = "GenAgent"

    # Host startup seam: the agent's name (e.g. "H2Code"). Call once from the
    # entry point before any name, env or path resolution (specs may call it
    # again to re-point the suite).
    def self.configure(name : String) : Nil
      @@product_name = name
      Home.configure(env: "#{env_prefix}_HOME", dir: ".#{slug}")
    end

    def self.product_name : String
      @@product_name
    end

    # Identifier form of the name — lowercase letters and digits only
    # ("H2Code" -> "h2code").
    def self.slug : String
      @@product_name.downcase.gsub(/[^a-z0-9]/, "")
    end

    # Env-var namespace of the product ("H2Code" -> "H2CODE").
    def self.env_prefix : String
      slug.upcase
    end

    # Full name of a brand-scoped env var: `env_key("PROVIDER")` ->
    # "H2CODE_PROVIDER" for the H2Code host.
    def self.env_key(suffix : String) : String
      "#{env_prefix}_#{suffix}"
    end

    # Reads a brand-scoped env var; nil when unset.
    def self.env(suffix : String) : String?
      ENV[env_key(suffix)]?
    end
  end
end
