require "./spec_helper"
require "../src/worktree"
require "../src/tools/skill"

describe GenAgent::Brand do
  # Brand / Home are process-global: snapshot and restore around each example
  # so the rest of the suite keeps running under the neutral default.
  around_each do |example|
    name = GenAgent::Brand.product_name
    env = GenAgent::Home.env
    dir = GenAgent::Home.dir_name
    begin
      example.run
    ensure
      GenAgent::Brand.configure(name)
      GenAgent::Home.configure(env, dir)
    end
  end

  it "defaults to a neutral identity" do
    GenAgent::Brand.product_name.should eq("GenAgent")
    GenAgent::Brand.slug.should eq("genagent")
    GenAgent::Brand.env_prefix.should eq("GENAGENT")
    GenAgent::Brand.env_key("PROVIDER").should eq("GENAGENT_PROVIDER")
    GenAgent::Home.env.should eq("GENAGENT_HOME")
    GenAgent::Home.dir_name.should eq(".genagent")
  end

  it "derives the whole identity from the host-provided name" do
    GenAgent::Brand.configure("H2Code")
    GenAgent::Brand.product_name.should eq("H2Code")
    GenAgent::Brand.slug.should eq("h2code")
    GenAgent::Brand.env_prefix.should eq("H2CODE")
    GenAgent::Brand.env_key("HOME").should eq("H2CODE_HOME")
    GenAgent::Home.env.should eq("H2CODE_HOME")
    GenAgent::Home.dir_name.should eq(".h2code")
  end

  it "keeps only lowercase letters and digits in the slug" do
    GenAgent::Brand.configure("My Agent!")
    GenAgent::Brand.slug.should eq("myagent")
    GenAgent::Brand.env_prefix.should eq("MYAGENT")
  end

  it "reads env vars under the brand prefix" do
    GenAgent::Brand.configure("H2Code")
    key = "H2CODE_PROVIDER"
    prev = ENV[key]?
    begin
      ENV[key] = "ollama"
      GenAgent::Brand.env("PROVIDER").should eq("ollama")
      GenAgent::Brand.env("UNSET_FOR_SPEC_XYZ").should be_nil
    ensure
      if prev
        ENV[key] = prev
      else
        ENV.delete(key)
      end
    end
  end

  it "names fork branches, the local remote and the skill tag after the slug" do
    GenAgent::Brand.configure("H2Code")
    GenAgent::Worktree.branch_prefix.should eq("h2code-")
    GenAgent::Worktree.branch_for("s1").should eq("h2code-s1")
    GenAgent::Worktree.local_origin.should eq("h2code-main")
    GenAgent::Tools::Skill.loaded_tag.should eq("h2code-skill-loaded")
  end

  it "fills brand placeholders in locale strings" do
    GenAgent::Brand.configure("H2Code")
    GenAgent.t("app.name").should eq("H2Code")
    GenAgent.t("errors.setup_hint").should contain("`h2code`")
    GenAgent.t("errors.setup_hint_provider").should contain("export H2CODE_PROVIDER=ollama")
    GenAgent.t("ui.mcp_config_hint").should contain("~/.h2code/mcp.json")
  end
end
