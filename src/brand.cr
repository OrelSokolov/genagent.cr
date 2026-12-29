module GenAgent
  # Host-configurable product branding: the name the agent identifies as in
  # prompts and tool descriptions. The host sets it at startup (H2Code sets
  # "H2Code"); the shard default is neutral so downstream products never
  # inherit another brand by accident.
  module Brand
    @@product_name : String = "GenAgent"

    def self.product_name : String
      @@product_name
    end

    def self.product_name=(name : String) : Nil
      @@product_name = name
    end
  end
end