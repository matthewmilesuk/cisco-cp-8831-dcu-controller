// Runs one JavaScript plugin, for the app. It swaps the same lines of JSON as any
// other plugin, so the app treats both alike. Being a program of its own means a
// script that runs away, or uses up its memory, can be stopped without harming the app.
import Foundation

let host = ScriptHost()
Thread.detachNewThread {
    while let line = readLine() { host.receive(line) }
    Thread.sleep(forTimeInterval: 1)    // the app has gone, or wants us gone
    exit(0)
}
dispatchMain()
