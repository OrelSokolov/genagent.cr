require "../spec_helper"

def setup_iservice
  GenAgent::Tools::InteractiveShell.service = GenAgent::Tools::InteractiveShellService.new
end

def new_tool
  GenAgent::Tools::InteractiveShellTool.new
end

# Run a diagnostic probe with a hard deadline (never hangs the suite); returns
# its exit status and captured output, or a timeout marker.
def probe(cmd : String, args : Array(String), timeout_s = 15) : String
  proc = Process.new(cmd, args, input: Process::Redirect::Close,
    output: Process::Redirect::Pipe, error: Process::Redirect::Pipe)
  deadline = Time.monotonic + timeout_s.seconds
  until proc.terminated? || Time.monotonic >= deadline
    sleep 50.milliseconds
  end
  unless proc.terminated?
    proc.terminate(graceful: false) rescue nil
    return "TIMED OUT after #{timeout_s}s (pid #{proc.pid})"
  end
  # Capture before `wait`: reaping closes the pipe IOs, after which reads
  # come back empty.
  out = (proc.output.gets_to_end rescue "")
  err = (proc.error.gets_to_end rescue "")
  status = proc.wait
  "exit=#{status.exit_status} out=#{out.inspect} err=#{err.inspect}"
rescue ex
  "raised #{ex.class}: #{ex.message}"
end

# Read from a session until `pattern` appears in the accumulated output or
# `timeout_s` elapses (interactive programs answer asynchronously). Returns
# early when the session dies — a dead session produces nothing more.
def read_until(session : GenAgent::Tools::ShellSession, pattern : String, timeout_s : Int32 = 10) : String
  deadline = Time.monotonic + timeout_s.seconds
  accumulated = ""
  while Time.monotonic < deadline
    accumulated += session.read_new_output(200)
    return accumulated if accumulated.includes?(pattern)
    unless session.alive?
      # Drain the exit message the watcher may have appended after the last
      # read so the failure output explains itself.
      return accumulated + session.read_new_output(100)
    end
  end
  accumulated
end

describe GenAgent::Tools::InteractiveShellTool do
  it "uses the canonical tool name" do
    new_tool.name.should eq(GenAgent::Tools::Names::INTERACTIVE_SHELL)
    new_tool.name.should eq("InteractiveShell")
  end

  it "rejects an unknown action" do
    setup_iservice
    result = new_tool.execute(JSON.parse(%({"action":"explode"})))
    result.is_error?.should be_true
    result.content.should contain("Unknown action")
  end

  it "round-trips input through cat and observes EOF exit" do
    setup_iservice
    result = new_tool.execute(JSON.parse(%({"action":"start","command":"cat"})))
    result.is_error?.should be_false
    session_id = result.content[/session_id: (\S+)/, 1]
    session_id.should_not be_nil

    result = new_tool.execute(JSON.parse(%({"action":"write","session_id":"#{session_id}","data":"hello\\n"})))
    result.is_error?.should be_false
    result.content.should contain("wrote")

    session = GenAgent::Tools::InteractiveShell.service.not_nil!.get(session_id).not_nil!
    read_until(session, "hello").should contain("hello")

    result = new_tool.execute(JSON.parse(%({"action":"close_input","session_id":"#{session_id}"})))
    result.is_error?.should be_false

    read_until(session, "exited with code 0")
    session.alive?.should be_false

    result = new_tool.execute(JSON.parse(%({"action":"kill","session_id":"#{session_id}"})))
    result.is_error?.should be_false
  end

  it "reports sessions via list and rejects unknown ids" do
    setup_iservice
    new_tool.execute(JSON.parse(%({"action":"start","command":"sleep 30"})))
    result = new_tool.execute(JSON.parse(%({"action":"list"})))
    result.is_error?.should be_false
    result.content.should contain("shell-1")
    result.content.should contain("sleep 30")

    result = new_tool.execute(JSON.parse(%({"action":"write","session_id":"shell-999","data":"x"})))
    result.is_error?.should be_true
    result.content.should contain("Session not found")

    GenAgent::Tools::InteractiveShell.service.not_nil!.stop_all
  end
end

# Integration: a real Python REPL — hello world, arithmetic, state carried
# across writes (the whole point of an interactive session).
describe "InteractiveShell python3 integration" do
  python_available = begin
    Process.run("python3", ["--version"],
      output: Process::Redirect::Close, error: Process::Redirect::Close)
    true
  rescue
    false
  end

  {% if flag?(:unix) %}
    it "holds a python3 REPL dialogue" do
      pending! "python3 not available" unless python_available
      setup_iservice

      result = new_tool.execute(JSON.parse(%({"action":"start","command":"python3 -i"})))
      result.is_error?.should be_false
      session_id = result.content[/session_id: (\S+)/, 1]
      session = GenAgent::Tools::InteractiveShell.service.not_nil!.get(session_id).not_nil!

      # Wait for the banner so the REPL is really accepting input. `start`
      # itself drains up to 300ms of output into its result (`do_start`), so
      # on a fast host the banner and the first prompt land there and the
      # session buffer is already empty — Python only prints the next prompt
      # after it gets a line of input. Only a slow/stalled startup (loaded CI
      # runner, well over the usual ~100ms) still leaves it for the session
      # read; that case keeps the generous 30s budget.
      banner = result.content
      banner += read_until(session, ">>>", 30) unless banner.includes?(">>>")
      unless banner.includes?(">>>")
        py_probe = probe("python3", ["-c", "import sys; print('probe-ok', sys.version.split()[0])"])
        env_probe = probe("/bin/bash", ["-c", "command -v python3; python3 --version 2>&1; echo PATH=$PATH"])
        fail("python3 REPL never printed a prompt. " \
             "banner=#{banner.inspect} alive=#{session.alive?} exit=#{session.exit_message.inspect} " \
             "py_probe=[#{py_probe}] env_probe=[#{env_probe}]")
      end

      # hello world
      session.write("print('hello world')\n")
      read_until(session, "hello world").should contain("hello world")

      # 2+2
      session.write("2+2\n")
      read_until(session, "4").should contain("4")

      # State must persist across writes: bind a variable, then use it.
      session.write("answer = 6 * 7\n")
      read_until(session, ">>>")
      session.write("answer\n")
      read_until(session, "42").should contain("42")

      session.kill
      read_until(session, "exited")
      session.alive?.should be_false
    end
  {% end %}
end
