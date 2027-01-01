require "../spec_helper"

describe GenAgent::Prompt::Template do
  it "substitutes variables" do
    result = GenAgent::Prompt::Template.render(
      "Hello {{name}}!",
      {"name" => "World"},
    )
    result.should eq("Hello World!")
  end

  it "supports spaced variable syntax" do
    result = GenAgent::Prompt::Template.render(
      "Hello {{ name }}!",
      {"name" => "World"},
    )
    result.should eq("Hello World!")
  end

  it "throws on undefined variables" do
    expect_raises(Exception, /Undefined template variables/) do
      GenAgent::Prompt::Template.render("Hello {{missing}}!", {} of String => String)
    end
  end

  it "leaves {{...}} text coming from variable values untouched" do
    # Variable values carry arbitrary user data (AGENTS.md content, directory
    # listings). A project documenting its own {{placeholder}} templates in
    # AGENTS.md must not crash the prompt render.
    result = GenAgent::Prompt::Template.render(
      "Hello {{name}}!",
      {"name" => "value with {{body}} inside"},
    )
    result.should eq("Hello value with {{body}} inside!")
  end

  it "processes {% if VAR %} blocks when VAR is non-empty" do
    result = GenAgent::Prompt::Template.render(
      "{% if SHOW %}visible{% endif %}",
      {"SHOW" => "yes"},
    )
    result.should contain("visible")
  end

  it "skips {% if VAR %} blocks when VAR is empty" do
    result = GenAgent::Prompt::Template.render(
      "before{% if HIDDEN %}hidden{% endif %}after",
      {"HIDDEN" => ""},
    )
    result.should eq("beforeafter")
  end

  it "supports {% if VAR == \"value\" %} conditionals" do
    result = GenAgent::Prompt::Template.render(
      "{% if OS == \"Linux\" %}linux{% endif %}",
      {"OS" => "Linux"},
    )
    result.should contain("linux")

    result2 = GenAgent::Prompt::Template.render(
      "{% if OS == \"Linux\" %}linux{% endif %}",
      {"OS" => "macOS"},
    )
    result2.should eq("")
  end

  it "supports {% if VAR != \"value\" %} conditionals" do
    result = GenAgent::Prompt::Template.render(
      "{% if OS != \"Windows\" %}unix{% endif %}",
      {"OS" => "Linux"},
    )
    result.should contain("unix")
  end

  it "supports {% else %} in conditionals" do
    result = GenAgent::Prompt::Template.render(
      "{% if EMPTY %}yes{% else %}no{% endif %}",
      {"EMPTY" => ""},
    )
    result.should contain("no")
  end
end

describe GenAgent::Prompt::SystemPrompt do
  it ".build includes key behavioral instructions from the JS system prompt" do
    prompt = GenAgent::Prompt::SystemPrompt.build(Dir.current)

    prompt.should contain("HIGHLY RECOMMENDED to make them in parallel")
    prompt.should contain("Write in the user's language")
    prompt.should contain("<system-reminder>")
    prompt.should contain("Date and Time")
    prompt.should contain("Ultimate Reminders")
    prompt.should contain("keep it stupidly simple")
    prompt.should contain(Dir.current)
  end

  it ".build includes OS and shell information" do
    prompt = GenAgent::Prompt::SystemPrompt.build(Dir.current)

    prompt.should contain("Operating System")
    prompt.should contain("Working Directory")
  end

  it ".build omits the Additional Directories section when no dirs given" do
    prompt = GenAgent::Prompt::SystemPrompt.build(Dir.current)

    prompt.should_not contain("## Additional Directories")
  end

  it ".build does not fail when AGENTS.md documents its own {{...}} templates" do
    # Regression: a project whose AGENTS.md contains template placeholder
    # syntax (e.g. a scaffolding tool's docs) used to crash startup with
    # "Undefined template variables: body" — user content is not a template.
    with_tmpdir do |dir|
      File.write(File.join(dir, "AGENTS.md"), "Templates: write {{body}} into {{name}}.")
      prompt = GenAgent::Prompt::SystemPrompt.build(dir)
      prompt.should contain("Templates: write {{body}} into {{name}}.")
    end
  end

  it ".build includes Additional Directories listing when dirs are provided" do
    tmp = Dir.tempdir
    prompt = GenAgent::Prompt::SystemPrompt.build(Dir.current, additional_dirs: [tmp])

    prompt.should contain("## Additional Directories")
    prompt.should contain(tmp)
  end

  it ".identity_block names the model and provider while keeping the GenAgent identity" do
    block = GenAgent::Prompt::SystemPrompt.identity_block("moonshot", "kimi-for-coding")

    block.should contain("# Identity")
    block.should contain("kimi-for-coding")
    block.should contain("moonshot")
    block.should contain("identify as GenAgent")
    block.should_not contain("{{")
  end
end
