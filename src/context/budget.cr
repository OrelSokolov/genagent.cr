module GenAgent
  module Context
    class Budget
      MAX_RESULT_CHARS = 50_000
      PREVIEW_CHARS    =  2_000

      # Lazy: Home.dir_name is set by the host's configure() at startup,
      # after class bodies run.
      def self.output_dir : String
        File.join(HomePort.home, Home.dir_name, "tool-results")
      end

      def self.budget(tool_name : String, tool_call_id : String, content : String) : {String, Bool}
        return {content, false} if content.size <= MAX_RESULT_CHARS

        Dir.mkdir_p(output_dir)

        uuid = Random::Secure.hex(8)
        file_name = "#{tool_name}-#{tool_call_id}-#{uuid}.txt"
        file_path = File.join(output_dir, file_name)

        File.write(file_path, content)

        preview = content[0...PREVIEW_CHARS]
        truncated = "[Output truncated. #{content.size} chars total. "
        truncated += "Full output saved to: #{file_path}. "
        truncated += "Use the Read tool with path=\"#{file_path}\" to view full output.]\n\n"
        truncated += preview

        {truncated, true}
      end
    end
  end
end
