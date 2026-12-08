import Foundation
import PulseMock

// pulse-mock: runs PulseMock on 127.0.0.1 for manual simulator sessions. Option and command parsing live in
// PulseMock (MockCLIOptions, MockCLICommand); this file only wires them to the process.

/// Writes `text` and a newline to standard error.
func printError(_ text: String) {
  FileHandle.standardError.write(Data((text + "\n").utf8))
}

/// Stops the server and exits 0 on SIGINT or SIGTERM. The returned sources must stay alive.
func installSignalHandlers(stopping mock: MockServer) -> [any DispatchSourceSignal] {
  [SIGINT, SIGTERM].map { number in
    signal(number, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
    source.setEventHandler {
      Task {
        await mock.stop()
        exit(0)
      }
    }
    source.resume()
    return source
  }
}

/// Reads commands from standard input until `quit` or end of input. End of input leaves the server running.
func runPrompt(_ mock: MockServer) async {
  do {
    for try await line in FileHandle.standardInput.bytes.lines {
      let command = MockCLICommand(line: line)
      let output = await command.run(on: mock)
      if !output.isEmpty { print(output) }
      if command == .quit {
        await mock.stop()
        exit(0)
      }
    }
  } catch {
    printError("pulse-mock: standard input failed: \(error)")
  }
}

func run() async -> Never {
  // Line-buffer stdout so the listening lines appear at once when piped.
  setvbuf(stdout, nil, _IOLBF, 0)

  let options: MockCLIOptions
  do throws(MockCLIError) {
    options = try MockCLIOptions.parse(Array(CommandLine.arguments.dropFirst()))
  } catch .helpRequested {
    print(MockCLIOptions.usage)
    exit(0)
  } catch {
    printError("pulse-mock: \(error.description)\n")
    printError(MockCLIOptions.usage)
    exit(64)  // EX_USAGE
  }

  let mock: MockServer
  do throws(MockServerError) {
    mock = try await MockServer.start(
      contractRoot: options.contractDirectory, port: options.port, condition: options.condition,
      configuration: options.configuration)
  } catch {
    printError(error.description)
    switch error {
    case .fixtures: exit(66)  // EX_NOINPUT
    case .bindFailed: exit(69)  // EX_UNAVAILABLE
    default: exit(70)  // EX_SOFTWARE
    }
  }

  let signalSources = installSignalHandlers(stopping: mock)
  print("""
    pulse-mock listening on \(mock.baseURL.absoluteString)  \
    (condition \(options.condition.name)\(options.pushCapability ? ", push capability on" : ""), \
    contract via \(mock.catalog.source.rawValue))
    Run the app with: -PulseDebugMockServer \(mock.baseURL.absoluteString)
    """)

  if options.interactive { await runPrompt(mock) }

  // Serve until a signal or `quit` exits the process.
  while true {
    try? await Task.sleep(for: .seconds(86_400))
    withExtendedLifetime(signalSources) {}
  }
}

await run()
