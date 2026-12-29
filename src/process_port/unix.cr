{% skip_file if flag?(:win32) %}

module GenAgent
  # POSIX adapter: force-kill via the kill(2) syscall with SIGKILL (signal 9).
  #
  # kill(2) is available on every POSIX target (Linux, macOS, BSDs), so a
  # single implementation covers all Unix builds. Signal 9 (SIGKILL) cannot be
  # caught or ignored, so the kernel reaps the process on the next scheduler
  # tick.
  class UnixProcessPort < ProcessPort
    def terminate(process : Process) : Nil
      process.terminate rescue nil # SIGTERM
    end

    def force_kill(process : Process) : Nil
      LibC.kill(process.pid, 9) rescue nil
    end

    # Descendant walk for kill_tree: `pgrep -P` per level, because macOS
    # has no /proc. Post-order — grandchildren die before their parent, so
    # nobody reparents mid-walk and escapes. A missing pgrep (busybox
    # containers) or a vanished pid degrades to killing nothing: the
    # caller's bounded drain still ends the wait. Direct SIGKILL —
    # descendants of a killed command are garbage, politeness buys nothing
    # and widens the PID-reuse window.
    def kill_tree(process : Process) : Nil
      walk_and_kill(process.pid, Set(Int64).new)
    end

    private def walk_and_kill(pid : Int64, seen : Set(Int64)) : Nil
      return if seen.includes?(pid)
      seen << pid
      each_child_pid(pid) do |child|
        walk_and_kill(child, seen)
        LibC.kill(child.to_i32!, 9) rescue nil
      end
    end

    private def each_child_pid(pid : Int64, &block : Int64 -> Nil) : Nil
      output = IO::Memory.new
      pgrep = Process.new("pgrep", ["-P", pid.to_s],
        input: Process::Redirect::Close,
        output: output,
        error: Process::Redirect::Close)
      pgrep.wait
      output.to_s.each_line do |line|
        child = line.strip.to_i64?
        yield child if child
      end
    rescue
      nil
    end
  end
end
