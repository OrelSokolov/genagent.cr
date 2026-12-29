require "json"
require "../brand"
require "./openai_chat_provider"
module GenAgent
  module LLM

    # Moonshot (Kimi) backend over the OpenAI Chat Completions protocol.
    # Auth is either an API key or a refreshable OAuth token created by the
    # managed `kimi-code` login.
    class MoonshotProvider < OpenAIChatProvider
      DEFAULT_ENDPOINT = "https://api.kimi.com/coding/v1"
      property oauth_host : String = "https://auth.kimi.com"
      property oauth_client_id : String = "17e5f671-d194-4dfb-9706-5516cb48c098"
      property oauth : OAuthCredentials?

      def initialize(model : String,
                     endpoint : String = DEFAULT_ENDPOINT,
                     oauth : OAuthCredentials? = nil,
                     api_key : String = "",
                     temperature : Float64? = nil,
                     max_tokens : Int32? = nil)
        # An unusable OAuth file (both tokens empty — leftover of an aborted
        # login) must NOT shadow a working api_key from the config: keep it
        # only when it can actually authenticate or refresh.
        @oauth = oauth.try(&.usable?) ? oauth : nil
        super(model, endpoint, api_key, temperature, max_tokens)
        # Moonshot speaks the top-level `thinking:{type,effort?}` object
        # for reasoning control, so this backend resolves effort through the
        # Moonshot wire dialect.
        @thinking_wire = ThinkingWire::Moonshot
        # Moonshot transport speaks `max_completion_tokens` (not the legacy alias).
        @uses_max_completion_tokens = true
      end

      def name : String
        "moonshot"
      end

      def token : String
        if oauth = @oauth
          if oauth.expired?
            oauth.refresh!(@oauth_host, @oauth_client_id)
            oauth.save(credentials_path) if File.exists?(credentials_path)
          end
          return oauth.bearer_token
        end
        @api_key
      end

      private def credentials_path : String
        home = HomePort.home
        File.join(home, ".kimi-code", "credentials", "kimi-code.json")
      end
    end

    Provider.register("moonshot", "Moonshot — Chat Completions (default)",
      label: "Moonshot (Kimi)", needs_key: true,
      default_endpoint: "https://api.kimi.com/coding/v1",
      default_model: "kimi-for-coding",
      key_hint: "Get a key at https://www.kimi.com/code/console") do |config, oauth|
      if (oauth.nil? || !oauth.usable?) && config.api_key.to_s.empty?
        raise ProviderConfigError.new(
          "No Moonshot credentials found. Either:\n" \
          "  1. Run `#{Brand.slug} token <TOKEN>` to store the token in #{Brand.product_name}'s config\n" \
          "  2. Set MOONSHOT_API_KEY environment variable\n" \
          "  3. Login with Moonshot's kimi-code CLI (creates ~/.kimi-code/credentials/kimi-code.json)")
      end
      MoonshotProvider.new(
        model: config.model || "kimi-for-coding",
        endpoint: config.endpoint || MoonshotProvider::DEFAULT_ENDPOINT,
        oauth: oauth,
        api_key: config.api_key.to_s,
        temperature: config.temperature,
      )
    end
  end
end
