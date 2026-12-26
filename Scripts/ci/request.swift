// SPDX-License-Identifier: MIT
// Makes one HTTPS request the way the app's public IP lookup does, says that it was answered (never what the
// answer was), closes the connection and stays, so that the probe can list what such a process holds open and see
// whether a recording of connections holds it. Never answered from a cache. Used by probe-app.sh and lookup-quiet.sh.
//   request <url>
import Foundation

guard CommandLine.arguments.count == 2, let url = URL(string: CommandLine.arguments[1]) else { exit(64) }
let session = URLSession(configuration: .ephemeral)
session.dataTask(with: url) { _, response, _ in
    guard let http = response as? HTTPURLResponse else { exit(1) }
    print("answered \(http.statusCode)")
    fflush(stdout)
    session.invalidateAndCancel()
}.resume()
DispatchQueue.main.asyncAfter(deadline: .now() + 60) { exit(0) }
dispatchMain()
