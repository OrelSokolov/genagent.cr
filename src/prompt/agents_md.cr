require "../home"
require "../llm/token_counter"

module GenAgent
  module Prompt
    class AgentsMd
      # The merged AGENTS.md is injected into every session's system prompt,
      # so an oversized file eats the same context chunk on every request.
      # Estimated tokens (4 chars/token); ~50k is a quarter of a 200k window.
      TOKEN_LIMIT = 50_000

      def self.discover(cwd : String) : String
        home = HomePort.home
        agent_home = Home.path

        paths = [] of String

        user_agents = File.join(agent_home, "AGENTS.md")
        paths << user_agents if File.exists?(user_agents)

        user_agents2 = File.join(home, ".agents", "AGENTS.md")
        paths << user_agents2 if File.exists?(user_agents2)

        # Cascade: collect AGENTS.md from the chain of directories between the
        # project root and cwd (inclusive at both ends), mirroring kimi-code's
        # `dirsRootToLeaf`. Point checks only — no recursive glob, which would
        # stat every file under the repo (including `.git/objects`).
        project_root = find_git_root(cwd) || cwd
        dirs = [] of String
        cur = File.expand_path(cwd)
        loop do
          dirs << cur
          break if cur == project_root
          parent = File.dirname(cur)
          break if parent == cur
          cur = parent
        end
        dirs.reverse! # root → leaf

        dirs.each do |dir|
          brand = File.join(dir, Home.dir_name, "AGENTS.md")
          paths << brand if File.exists?(brand) && !paths.includes?(brand)
          generic = File.join(dir, "AGENTS.md")
          paths << generic if File.exists?(generic) && !paths.includes?(generic)
        end

        paths.sort_by! { |p| p.size }

        return "" if paths.empty?

        sections = [] of String
        paths.each do |p|
          content = File.read(p).strip
          next if content.empty?
          rel = relative_to(p, cwd)
          sections << "<!-- From: #{rel} -->\n#{content}"
        end

        result = sections.join("\n\n")

        if warning = size_warning(result)
          STDERR.puts warning
        end

        result
      end

      # Red startup error when the merged AGENTS.md blows past the token
      # budget: the content is merged into every session's system prompt, so
      # this cost recurs on every request until the file is compressed.
      def self.size_warning(content : String) : String?
        tokens = LLM::TokenCounter.estimate(content)
        return nil if tokens <= TOKEN_LIMIT
        "\e[31mError: AGENTS.md exceeds 50k tokens (~#{tokens}) — compress it; " \
        "the merged content is injected into every session's system prompt.\e[0m"
      end

      private def self.find_git_root(cwd : String) : String?
        current = cwd
        loop do
          if Dir.exists?(File.join(current, ".git"))
            return current
          end
          parent = File.dirname(current)
          break if parent == current
          current = parent
        end
        nil
      end

      private def self.relative_to(path : String, base : String) : String
        if path.starts_with?(base)
          rel = path[base.size..]
          rel.lchop('/')
        else
          path
        end
      end
    end
  end
end
