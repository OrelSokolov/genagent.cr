require "../spec_helper"
require "../../src/tools/ask_user_question"

# Тестовый QuestionService: возвращает заданный результат.
private class FakeService < GenAgent::Tools::QuestionService
  def initialize(&block : GenAgent::Tools::QuestionRequest, GenAgent::Loop::AbortController? -> GenAgent::Tools::QuestionResult?)
    @block = block
  end

  def request(req : GenAgent::Tools::QuestionRequest, signal : GenAgent::Loop::AbortController?) : GenAgent::Tools::QuestionResult?
    @block.call(req, signal)
  end
end

private class FakeTasks < GenAgent::Tools::AgentTaskService
  getter registered = [] of {String, Int32}

  def register_question_task(description : String, question_count : Int32, &_run : GenAgent::Loop::AbortController? -> String) : String
    @registered << {description, question_count}
    "task-#{registered.size}"
  end

  def task_status(task_id : String) : String?
    "running"
  end
end

describe GenAgent::Tools::AskUserQuestion do
  after_each do
    GenAgent::Tools::AskUserQuestion.service = nil
    GenAgent::Tools::AskUserQuestion.tasks = nil
  end

  it "exposes the JS-name and identical schema" do
    tool = GenAgent::Tools::AskUserQuestion.new
    tool.name.should eq(GenAgent::Tools::Names::ASK_USER_QUESTION)
    tool.description.should contain("structured options")

    props = tool.parameters["properties"].as_h
    props.has_key?("questions").should be_true
    props.has_key?("background").should be_true

    qschema = props["questions"].as_h
    qschema["minItems"].as_i.should eq(1)
    qschema["maxItems"].as_i.should eq(4)

    items = qschema["items"].as_h
    items["additionalProperties"].as_bool.should be_false

    opts = items["properties"].as_h["options"].as_h
    opts["minItems"].as_i.should eq(2)
    opts["maxItems"].as_i.should eq(4)
  end

  it "fails when questions is missing" do
    tool = GenAgent::Tools::AskUserQuestion.new
    result = tool.execute(JSON.parse(%({})))
    result.is_error?.should be_true
    result.content.should contain("questions")
  end

  it "fails when there are too many questions" do
    tool = GenAgent::Tools::AskUserQuestion.new
    qs = (1..5).map { |i| %( {"question":"Q#{i}?","options":[{"label":"a"},{"label":"b"}]} ) }.join(",")
    result = tool.execute(JSON.parse(%({ "questions": [#{qs}] })))
    result.is_error?.should be_true
    result.content.should contain("between 1 and 4")
  end

  it "fails when an option array has fewer than 2 entries" do
    tool = GenAgent::Tools::AskUserQuestion.new
    result = tool.execute(JSON.parse(%({
      "questions": [{"question": "Q?", "options": [{"label": "alone"}]}]
    })))
    result.is_error?.should be_true
    result.content.should contain("between 2 and 4")
  end

  it "fails when question text is empty" do
    tool = GenAgent::Tools::AskUserQuestion.new
    result = tool.execute(JSON.parse(%({
      "questions": [{"question": "", "options": [{"label":"a"},{"label":"b"}]}]
    })))
    result.is_error?.should be_true
    result.content.should contain("question")
  end

  it "fails on duplicate question text" do
    tool = GenAgent::Tools::AskUserQuestion.new
    result = tool.execute(JSON.parse(%({
      "questions": [
        {"question": "Same?", "options": [{"label":"a"},{"label":"b"}]},
        {"question": "Same?", "options": [{"label":"c"},{"label":"d"}]}
      ]
    })))
    result.is_error?.should be_true
    result.content.should contain("duplicate question text")
    result.content.should contain("Rephrase the duplicates")
  end

  it "fails on duplicate option label within a question" do
    tool = GenAgent::Tools::AskUserQuestion.new
    result = tool.execute(JSON.parse(%({
      "questions": [
        {"question": "Q?", "options": [{"label":"a"},{"label":"a"}]}
      ]
    })))
    result.is_error?.should be_true
    result.content.should contain("duplicate option label")
  end

  it "allows the same label across different questions" do
    GenAgent::Tools::AskUserQuestion.service = FakeService.new do |_req, _sig|
      h = GenAgent::Tools::QuestionResult.new
      h["Q1?"] = "a"
      h["Q2?"] = "a"
      h
    end

    tool = GenAgent::Tools::AskUserQuestion.new
    result = tool.execute(JSON.parse(%({
      "questions": [
        {"question": "Q1?", "options": [{"label":"a"},{"label":"b"}]},
        {"question": "Q2?", "options": [{"label":"a"},{"label":"b"}]}
      ]
    })))
    result.is_error?.should be_false
    result.content.should contain(%("Q1?":"a"))
    result.content.should contain(%("Q2?":"a"))
  end

  it "renders answered JSON without method field" do
    GenAgent::Tools::AskUserQuestion.service = FakeService.new do |_req, _sig|
      h = GenAgent::Tools::QuestionResult.new
      h["DB?"] = "SQLite"
      h
    end

    tool = GenAgent::Tools::AskUserQuestion.new
    result = tool.execute(JSON.parse(%({
      "questions": [{"question":"DB?","options":[{"label":"SQLite"},{"label":"Postgres"}]}]
    })))
    result.is_error?.should be_false
    result.content.should contain(%("answers":))
    result.content.should contain(%("DB?":"SQLite"))
    result.content.should_not contain("method")
  end

  it "renders dismissed when service returns nil" do
    GenAgent::Tools::AskUserQuestion.service = FakeService.new { |_req, _sig| nil }

    tool = GenAgent::Tools::AskUserQuestion.new
    result = tool.execute(JSON.parse(%({
      "questions": [{"question":"Q?","options":[{"label":"a"},{"label":"b"}]}]
    })))
    result.is_error?.should be_false
    result.content.should contain("User dismissed the question")
    result.content.should contain(%("answers":{}))
    result.content.should contain(%("note":))
  end

  it "renders dismissed when service returns empty hash" do
    GenAgent::Tools::AskUserQuestion.service = FakeService.new do |_req, _sig|
      GenAgent::Tools::QuestionResult.new
    end

    tool = GenAgent::Tools::AskUserQuestion.new
    result = tool.execute(JSON.parse(%({
      "questions": [{"question":"Q?","options":[{"label":"a"},{"label":"b"}]}]
    })))
    result.is_error?.should be_false
    result.content.should contain("dismissed")
  end

  it "returns UNSUPPORTED error on NotImplementedError" do
    GenAgent::Tools::AskUserQuestion.service = FakeService.new do |_req, _sig|
      raise NotImplementedError.new("not supported")
    end

    tool = GenAgent::Tools::AskUserQuestion.new
    result = tool.execute(JSON.parse(%({
      "questions": [{"question":"Q?","options":[{"label":"a"},{"label":"b"}]}]
    })))
    result.is_error?.should be_true
    result.content.should contain("Do NOT call this tool again")
  end

  it "returns dismissed (not error) on a generic service exception" do
    GenAgent::Tools::AskUserQuestion.service = FakeService.new do |_req, _sig|
      raise Exception.new("connection lost")
    end

    tool = GenAgent::Tools::AskUserQuestion.new
    result = tool.execute(JSON.parse(%({
      "questions": [{"question":"Q?","options":[{"label":"a"},{"label":"b"}]}]
    })))
    result.is_error?.should be_false
    result.content.should contain("dismissed")
    result.content.should_not contain("Do NOT call")
  end

  it "returns unsupported failure when no service is registered" do
    tool = GenAgent::Tools::AskUserQuestion.new
    result = tool.execute(JSON.parse(%({
      "questions": [{"question":"Q?","options":[{"label":"a"},{"label":"b"}]}]
    })))
    result.is_error?.should be_true
    result.content.should contain("does not support interactive questions")
  end

  it "re-raises AbortError" do
    GenAgent::Tools::AskUserQuestion.service = FakeService.new do |_req, _sig|
      raise GenAgent::Tools::AbortError.new("aborted")
    end

    tool = GenAgent::Tools::AskUserQuestion.new
    expect_raises(GenAgent::Tools::AbortError) do
      tool.execute(JSON.parse(%({
        "questions": [{"question":"Q?","options":[{"label":"a"},{"label":"b"}]}]
      })))
    end
  end

  it "renders immediate background response with task_id" do
    GenAgent::Tools::AskUserQuestion.service = FakeService.new do |_req, _sig|
      GenAgent::Tools::QuestionResult.new
    end
    tasks = FakeTasks.new
    GenAgent::Tools::AskUserQuestion.tasks = tasks

    tool = GenAgent::Tools::AskUserQuestion.new
    result = tool.execute(JSON.parse(%({
      "background": true,
      "questions": [{"question":"Q?","options":[{"label":"a"},{"label":"b"}]}]
    })))
    result.is_error?.should be_false
    result.content.should contain("task_id: task-1")
    result.content.should contain("status: running")
    result.content.should contain("automatic_notification: true")
    result.content.should contain("next_step:")
    tasks.registered.size.should eq(1)
  end

  it "falls back to foreground when tasks service is missing despite background=true" do
    GenAgent::Tools::AskUserQuestion.service = FakeService.new do |_req, _sig|
      h = GenAgent::Tools::QuestionResult.new
      h["Q?"] = "a"
      h
    end

    tool = GenAgent::Tools::AskUserQuestion.new
    result = tool.execute(JSON.parse(%({
      "background": true,
      "questions": [{"question":"Q?","options":[{"label":"a"},{"label":"b"}]}]
    })))
    result.is_error?.should be_false
    result.content.should contain(%("answers":))
  end

  it "builds question description with +N more suffix" do
    tool = GenAgent::Tools::AskUserQuestion.new
    q1 = GenAgent::Tools::QuestionItem.new(question: "First?", options: [
      GenAgent::Tools::QuestionOption.new(label: "a"),
      GenAgent::Tools::QuestionOption.new(label: "b"),
    ])
    tool.question_description([q1]).should eq("First?")

    q2 = GenAgent::Tools::QuestionItem.new(question: "Second?", options: [
      GenAgent::Tools::QuestionOption.new(label: "a"),
      GenAgent::Tools::QuestionOption.new(label: "b"),
    ])
    tool.question_description([q1, q2]).should eq("First? (+1 more)")
  end

  it "uses fallback description when questions have empty text" do
    tool = GenAgent::Tools::AskUserQuestion.new
    q = GenAgent::Tools::QuestionItem.new(question: "   ", options: [
      GenAgent::Tools::QuestionOption.new(label: "a"),
      GenAgent::Tools::QuestionOption.new(label: "b"),
    ])
    tool.question_description([q]).should eq("Ask user question")
  end
end
