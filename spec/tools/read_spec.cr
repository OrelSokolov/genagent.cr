require "../spec_helper"

describe GenAgent::Tools::Read do
  it "exposes JS-schema parameter names" do
    read = GenAgent::Tools::Read.new("/tmp")
    params = read.parameters
    props = params["properties"].as_h
    props.has_key?("path").should be_true
    props.has_key?("line_offset").should be_true
    props.has_key?("n_lines").should be_true
    props.has_key?("filePath").should be_false
    props.has_key?("offset").should be_false
    props.has_key?("limit").should be_false
    required = params["required"].as_a.map(&.to_s)
    required.should contain("path")
  end

  it "reads a small file with N\\tcontent line format" do
    path = "/tmp/genagent-test-read-basic.txt"
    File.write(path, "alpha\nbeta\ngamma\n")

    read = GenAgent::Tools::Read.new("/tmp")
    result = read.execute(JSON.parse(%({"path":"genagent-test-read-basic.txt"})))
    result.is_error?.should be_false
    result.content.should contain("1\talpha")
    result.content.should contain("2\tbeta")
    result.content.should contain("3\tgamma")
    result.content.should contain("<system>")
    result.content.should contain("3 lines read from file starting from line 1.")
    result.content.should contain("Total lines in file: 3.")
  end

  it "still accepts legacy filePath/offset/limit args" do
    path = "/tmp/genagent-test-read-legacy.txt"
    File.write(path, "one\ntwo\nthree\nfour\n")

    read = GenAgent::Tools::Read.new("/tmp")
    result = read.execute(JSON.parse(%({"filePath":"genagent-test-read-legacy.txt","offset":2,"limit":2})))
    result.is_error?.should be_false
    result.content.should contain("2\ttwo")
    result.content.should contain("3\tthree")
    result.content.should_not contain("1\tone")
    result.content.should_not contain("4\tfour")
  end

  it "errors when path is missing" do
    read = GenAgent::Tools::Read.new("/tmp")
    result = read.execute(JSON.parse(%({})))
    result.is_error?.should be_true
    result.content.should contain("No path provided")
  end

  it "errors when file does not exist" do
    read = GenAgent::Tools::Read.new("/tmp")
    result = read.execute(JSON.parse(%({"path":"genagent-test-read-missing.txt"})))
    result.is_error?.should be_true
    result.content.should contain("does not exist")
  end

  it "errors when path is a directory" do
    dir = "/tmp/genagent-test-read-dir"
    Dir.mkdir_p(dir)

    read = GenAgent::Tools::Read.new("/tmp")
    result = read.execute(JSON.parse(%({"path":"genagent-test-read-dir"})))
    result.is_error?.should be_true
    result.content.should contain("not a file")
  end

  it "blocks sensitive files via PathAccess (.env)" do
    path = "/tmp/genagent-test-read-env/.env"
    Dir.mkdir_p("/tmp/genagent-test-read-env")
    File.write(path, "SECRET=shhh\n")

    read = GenAgent::Tools::Read.new("/tmp/genagent-test-read-env")
    result = read.execute(JSON.parse(%({"path":".env"})))
    result.is_error?.should be_true
    result.content.should contain("sensitive")
    result.content.should_not contain("shhh")
  end

  it "allows .env.example (sensitive-file exemption)" do
    path = "/tmp/genagent-test-read-envex/.env.example"
    Dir.mkdir_p("/tmp/genagent-test-read-envex")
    File.write(path, "SECRET=placeholder\n")

    read = GenAgent::Tools::Read.new("/tmp/genagent-test-read-envex")
    result = read.execute(JSON.parse(%({"path":".env.example"})))
    result.is_error?.should be_false
    result.content.should contain("SECRET=placeholder")
  end

  it "rejects relative paths that escape the workspace" do
    read = GenAgent::Tools::Read.new("/tmp")
    result = read.execute(JSON.parse(%({"path":"../genagent-test-read-escape.txt"})))
    result.is_error?.should be_true
    result.content.should contain("not an absolute path")
  end

  it "rejects files containing NUL bytes" do
    path = "/tmp/genagent-test-read-nul.bin"
    File.write(path, String.build { |io| io << "foo\0bar" })

    read = GenAgent::Tools::Read.new("/tmp")
    result = read.execute(JSON.parse(%({"path":"genagent-test-read-nul.bin"})))
    result.is_error?.should be_true
    result.content.should contain("not readable as UTF-8 text")
  end

  it "rejects non-UTF-8 bytes" do
    path = "/tmp/genagent-test-read-badutf8.bin"
    File.write(path, Bytes[0xff, 0xfe, 0x00])

    # Skip if File.write(String) coerced into something readable — write raw bytes.
    File.write(path, Bytes[0xff, 0xfe, 0xfd])
    read = GenAgent::Tools::Read.new("/tmp")
    result = read.execute(JSON.parse(%({"path":"genagent-test-read-badutf8.bin"})))
    result.is_error?.should be_true
    result.content.should contain("not readable as UTF-8 text")
  end

  it "respects line_offset and n_lines" do
    path = "/tmp/genagent-test-read-window.txt"
    File.write(path, (1..10).join('\n') + '\n')

    read = GenAgent::Tools::Read.new("/tmp")
    result = read.execute(JSON.parse(%({"path":"genagent-test-read-window.txt","line_offset":4,"n_lines":3})))
    result.is_error?.should be_false
    result.content.should contain("4\t4")
    result.content.should contain("5\t5")
    result.content.should contain("6\t6")
    result.content.should_not contain("\t7\n")
    result.content.should contain("3 lines read from file starting from line 4.")
  end

  it "returns an empty result instead of raising when line_offset is past EOF" do
    path = "/tmp/genagent-test-read-past-eof.txt"
    File.write(path, (1..10).join('\n') + '\n')

    read = GenAgent::Tools::Read.new("/tmp")
    result = read.execute(JSON.parse(%({"path":"genagent-test-read-past-eof.txt","line_offset":500})))
    result.is_error?.should be_false
    result.content.should contain("No lines read from file.")
    result.content.should contain("Total lines in file: 10.")

    result = read.execute(JSON.parse(%({"path":"genagent-test-read-past-eof.txt","line_offset":11})))
    result.is_error?.should be_false
    result.content.should contain("No lines read from file.")
  end

  it "reads from the end of file with a negative line_offset" do
    path = "/tmp/genagent-test-read-tail.txt"
    File.write(path, (1..10).join('\n') + '\n')

    read = GenAgent::Tools::Read.new("/tmp")
    result = read.execute(JSON.parse(%({"path":"genagent-test-read-tail.txt","line_offset":-3})))
    result.is_error?.should be_false
    result.content.should contain("8\t8")
    result.content.should contain("9\t9")
    result.content.should contain("10\t10")
    result.content.should contain("3 lines read from file starting from line 8.")
  end

  it "folds pure CRLF files to LF for display" do
    path = "/tmp/genagent-test-read-crlf.txt"
    File.write(path, "alpha\r\nbeta\r\n")

    read = GenAgent::Tools::Read.new("/tmp")
    result = read.execute(JSON.parse(%({"path":"genagent-test-read-crlf.txt"})))
    result.is_error?.should be_false
    result.content.should contain("1\talpha")
    result.content.should contain("2\tbeta")
    result.content.should_not contain("\r")
    result.content.should contain("Total lines in file: 2.")
  end

  it "renders mixed line endings with visible \\r" do
    path = "/tmp/genagent-test-read-mixed.txt"
    File.write(path, "alpha\r\nbeta\rgamma\n")

    read = GenAgent::Tools::Read.new("/tmp")
    result = read.execute(JSON.parse(%({"path":"genagent-test-read-mixed.txt"})))
    result.is_error?.should be_false
    # Lone CR inside "beta\rgamma" must be rendered as literal `\r`.
    result.content.should contain("\\r")
    result.content.should contain("carriage-return line endings are shown as")
  end

  it "truncates lines longer than MAX_LINE_LENGTH" do
    long = "x" * (GenAgent::Tools::Read::MAX_LINE_LENGTH + 100)
    path = "/tmp/genagent-test-read-long.txt"
    File.write(path, long + '\n')

    read = GenAgent::Tools::Read.new("/tmp")
    result = read.execute(JSON.parse(%({"path":"genagent-test-read-long.txt"})))
    result.is_error?.should be_false
    result.content.should contain("...")
    result.content.should contain("were truncated.")
  end

  it "stops at the MAX_BYTES budget" do
    read = GenAgent::Tools::Read.new("/tmp")
    # Each rendered line ~ 200 bytes; 600 lines > 100KB.
    line = "y" * 199
    path = "/tmp/genagent-test-read-bytes.txt"
    File.write(path, (1..600).map { line }.join('\n') + '\n')

    result = read.execute(JSON.parse(%({"path":"genagent-test-read-bytes.txt"})))
    result.is_error?.should be_false
    result.content.should contain("Max #{GenAgent::Tools::Read::MAX_BYTES} bytes reached.")
  end

  it "caps n_lines at MAX_LINES" do
    path = "/tmp/genagent-test-read-cap.txt"
    File.write(path, (1..3000).join('\n') + '\n')

    read = GenAgent::Tools::Read.new("/tmp")
    result = read.execute(JSON.parse(%({"path":"genagent-test-read-cap.txt","n_lines":5000})))
    result.is_error?.should be_false
    result.content.should contain("Max #{GenAgent::Tools::Read::MAX_LINES} lines reached.")
    result.content.should contain("Total lines in file: 3000.")
  end

  it "reports end of file when fewer lines are available" do
    path = "/tmp/genagent-test-read-eof.txt"
    File.write(path, "only\n")

    read = GenAgent::Tools::Read.new("/tmp")
    result = read.execute(JSON.parse(%({"path":"genagent-test-read-eof.txt","n_lines":50})))
    result.is_error?.should be_false
    result.content.should contain("End of file reached.")
  end

  it "treats an empty file as zero lines" do
    path = "/tmp/genagent-test-read-empty.txt"
    File.write(path, "")

    read = GenAgent::Tools::Read.new("/tmp")
    result = read.execute(JSON.parse(%({"path":"genagent-test-read-empty.txt"})))
    result.is_error?.should be_false
    result.content.should contain("No lines read from file.")
    result.content.should contain("Total lines in file: 0.")
  end
end
