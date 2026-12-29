require "./types"
require "./http_transport"
require "uri"
require "http/client"
require "json"
require "../config/config"
module GenAgent
  module LLM

    class OAuthCredentials
      include JSON::Serializable

      property access_token : String
      property refresh_token : String
      property expires_at : Int64 = 0
      property token_type : String = "Bearer"
      property expires_in : Int32 = 900

      def initialize(@access_token : String, @refresh_token : String,
                     @expires_at : Int64 = 0, @token_type : String = "Bearer",
                     @expires_in : Int32 = 900)
      end

      def self.load(path : String) : OAuthCredentials?
        return nil unless File.exists?(path)
        from_json(File.read(path))
      rescue ex
        STDERR.puts "Warning: failed to load OAuth credentials: #{ex.message}"
        nil
      end

      def save(path : String) : Nil
        dir = File.dirname(path)
        Dir.mkdir_p(dir) unless Dir.exists?(dir)
        File.write(path, to_json)
      end

      def expired? : Bool
        Time.unix(@expires_at) - Time.utc < 60.seconds
      end

      # A credentials file can exist but be useless — e.g. a half-written
      # login leaves both tokens empty. Treat that as "no credentials" so
      # provider construction fails with the login instructions instead of
      # sending a refresh request with an empty refresh_token (OAuth answers
      # 400 "missing a required parameter").
      def usable? : Bool
        !@access_token.empty? || !@refresh_token.empty?
      end

      def refresh!(oauth_host : String, client_id : String,
                   transport : HttpTransport? = nil) : Nil
        form = "grant_type=refresh_token&refresh_token=#{URI.encode_path(@refresh_token)}&client_id=#{client_id}"
        headers = HTTP::Headers.new
        headers["Content-Type"] = "application/x-www-form-urlencoded"
        headers["Accept"] = "application/json"

        # OAuth refresh uses a plaintext POST and does not go through the
        # OpenAIChatProvider transport; proxy support here is intentionally
        # minimal. Users behind a corporate proxy should refresh tokens via
        # `h2code --login` on a network path that does not require it, or set
        # the tokens manually.
        uri = URI.parse("#{oauth_host}/api/oauth/token")
        t = transport || HttpTransport::RealHttpTransport.new(->(u : URI) { HTTP::Client.new(u) })
        response = t.request("POST", uri, headers, form)
        if response.status_code == 200
          data = JSON.parse(response.body)
          @access_token = data["access_token"].to_s
          @refresh_token = data["refresh_token"].to_s
          @expires_in = data["expires_in"].to_s.to_i? || 900
          @expires_at = (Time.utc.to_unix + @expires_in)
          @token_type = data["token_type"]?.try(&.to_s) || "Bearer"
        else
          raise "Token refresh failed (#{response.status_code}): #{response.body}"
        end
      end

      def bearer_token : String
        @access_token
      end
    end
    # Raised when a provider cannot be built from the current config (missing
    # credentials, unknown name, ...). At startup it is rescued and turned into
    # an exit; at runtime the /provider selector catches it to show an inline
    # error without leaving the TUI.
    class ProviderConfigError < Exception
    end

    # Abstract base for all chat-completion backends.
    #
    # A Provider converts the shared Message / ToolDefinition types into a
    # provider-specific request, streams the response back as MessagePart
    # deltas, and returns the aggregated StepResult. The agent loop depends
    # only on this abstraction, so a new backend can be added by subclassing
    # Provider and appending a `Provider.register` call to it.
    abstract class Provider
      # Debug logging toggle, propagated from Config.debug. When true,
      # providers emit verbose stderr diagnostics (e.g. failed SSE parses).
      property? debug : Bool = false

      # Short stable identifier for the backend ("moonshot", "openai", ...).
      # Surfaced by the /provider selector and the status footer.
      abstract def name : String

      # Upstream model name sent to the API (e.g. "kimi-for-coding").
      abstract def model_name : String

      # Fetch the list of model IDs available on this backend via
      # GET /models. Used by the /model selector at runtime.
      abstract def fetch_models : Array(String)

      # Send a conversation to the model and stream the response.
      #
      # Yields each streaming MessagePart (text deltas, tool-call deltas,
      # usage, finish reason) as they arrive, then returns the aggregated
      # StepResult. `aborted` is polled so the provider can tear down an
      # in-flight connection when the user cancels.
      abstract def chat(messages : Array(Message), tools : Array(ToolDefinition)?,
                        system_prompt : String? = nil,
                        aborted : -> Bool = -> { false },
                        &block : MessagePart ->) : StepResult

      # Whether the active model accepts only `{"type":"text"}` content
      # parts. When true, the transport strips image/audio/video blocks
      # from the message history before sending — text-only endpoints
      # (e.g. GLM coding-plan models) reject them with HTTP 400. Set from
      # the config's per-model `text_only_models` mark, or flipped
      # automatically by the agent loop when the endpoint rejects media.
      property? text_only : Bool = false

      # Runtime request-config hooks. The base Provider no-ops them so the
      # agent loop can call them uniformly on any backend; OpenAIChatProvider
      # overrides to fold them into the request body (prompt-cache key, thinking
      # effort, per-step completion-token budget clamp). Providers that do not
      # support a given field simply ignore it.
      def prompt_cache_key=(key : String?) : Nil
      end

      def thinking_effort=(effort : String?) : Nil
      end

      # Returns the current thinking-effort hint or nil. The base Provider
      # always returns nil (no concept of effort); OpenAIChatProvider
      # overrides to expose the configured value.
      def thinking_effort : String?
        nil
      end

      def max_context_tokens=(tokens : Int32?) : Nil
      end

      # The context window this provider clamps the completion budget
      # against, when known. The base returns nil (unknown); OpenAIChatProvider
      # exposes its configured (and possibly dynamically clamped) value.
      def max_context_tokens : Int32?
        nil
      end

      # Provider/model-specific default context window, in tokens. Used by
      # `configure_provider` instead of the global `max_context_tokens`
      # default when the user has not configured the window explicitly —
      # backends whose models ship larger windows than the global default
      # (e.g. GLM-5.2's 1M context) then get their real size. Base returns
      # nil (no provider default — use the configured window).
      def default_context_tokens : Int32?
        nil
      end

      # Resolve the effective context window for a provider: an explicitly
      # configured window wins; otherwise a provider/model-specific default
      # (see #default_context_tokens) replaces the global default.
      # `configure_provider` applies this, then clamps to any
      # backend-reported limit (fetch_context_limit).
      def self.resolve_context_window(provider : Provider, configured : Int32,
                                      configured_explicit : Bool) : Int32
        if !configured_explicit
          if (default = provider.default_context_tokens) && default > 0
            return default
          end
        end
        configured
      end

      # Updated by the agent before each step so the provider can clamp the
      # completion budget against the remaining context window.
      def used_context_tokens=(tokens : Int32) : Nil
      end

      # Dynamically discover the backend's real context-window limit, in
      # tokens. Only backends with a server-reported fixed window (local
      # engines like Strata: GET /health `max_context`) override this — the
      # base returns nil, meaning "not discoverable, keep the configured
      # window". Implementations memoize and swallow network failures so a
      # discovery hiccup never breaks chat.
      def fetch_context_limit : Int32?
        nil
      end

      # Provider base URL / endpoint, when the backend has one. Used by the
      # WebSearch service to derive the Moonshot search URL. Base Provider
      # returns nil; OpenAIChatProvider overrides with its endpoint.
      def base_url : String?
        nil
      end

      # Current bearer token / API key for outbound requests. Used by the
      # WebSearch service to authorize Moonshot search calls. Base Provider
      # returns nil; OpenAIChatProvider overrides with its auth token.
      def auth_token : String?
        nil
      end

      # Metadata for a selectable backend, listed by the /provider command and
      # the first-run setup wizard. Carries both the selector description and
      # the wizard-facing fields (label, key requirement, defaults). The
      # registry is the single source of truth — every place that lists
      # backends enumerates this, so a new provider appears everywhere by
      # adding one `Provider.register` call.
      struct ProviderInfo
        property name : String
        property description : String
        # Human-facing label shown in the first-run wizard selector.
        property label : String
        # Whether this backend requires an API key (true) or runs keyless
        # (local servers like ollama / lmstudio).
        property? needs_key : Bool
        property default_endpoint : String
        property default_model : String
        property key_hint : String
        # Hidden backends are excluded from the first-run wizard but still
        # reachable via `/provider` and config (used by `mock`).
        property? hidden : Bool

        def initialize(@name : String, @description : String,
                       @label : String = @name, @needs_key : Bool = true,
                       @default_endpoint : String = "", @default_model : String = "",
                       @key_hint : String = "", @hidden : Bool = false)
        end
      end

      # One registered backend: the metadata shown in selectors plus the
      # factory that builds a live `Provider` from a `Config` (and optional
      # OAuth creds). The registry is the single source of truth — both the
      # `/provider` selector, the setup wizard, and `build_named_provider`
      # enumerate it, so adding a backend is just one `Provider.register`
      # call in its file.
      struct Registration
        getter info : ProviderInfo
        getter builder : Proc(Config::Config, OAuthCredentials?, Provider)

        def initialize(@info : ProviderInfo,
                       @builder : Proc(Config::Config, OAuthCredentials?, Provider))
        end
      end

      @@registry = [] of Registration

      # Register a backend under a stable name. Each provider file calls this
      # at top level so `require`-ing the file is enough to make the backend
      # appear in selectors, the setup wizard, and `build_named_provider` — no
      # second list to keep in sync.
      #
      # Wizard metadata (`label`, `needs_key`, `default_endpoint`,
      # `default_model`, `key_hint`) is supplied as named args so the registry
      # stays the single source of truth. `hidden` excludes a backend from the
      # first-run wizard (e.g. `mock`) while keeping it usable elsewhere.
      def self.register(name : String, description : String, *,
                        label : String = name, needs_key : Bool = true,
                        default_endpoint : String = "", default_model : String = "",
                        key_hint : String = "", hidden : Bool = false,
                        &builder : Config::Config, OAuthCredentials? -> Provider) : Nil
        info = ProviderInfo.new(name, description, label, needs_key,
          default_endpoint, default_model, key_hint, hidden)
        @@registry << Registration.new(info, builder)
      end

      # All registered backends, sorted A→Z by name.
      def self.providers : Array(ProviderInfo)
        @@registry.map(&.info).sort_by!(&.name)
      end

      # Backends visible in the first-run wizard (hidden ones excluded).
      def self.wizard_choices : Array(ProviderInfo)
        providers.reject(&.hidden?)
      end

      def self.known_provider?(name : String) : Bool
        @@registry.any? { |r| r.info.name == name }
      end

      def self.find(name : String) : Registration?
        @@registry.find { |r| r.info.name == name }
      end
    end

    DEFAULT_PROVIDER_NAME = nil
  end
end
