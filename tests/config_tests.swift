// config_tests.swift — the one optional config file: missing = every extra off; bad values = that extra off. Build: tools/test.sh
import Foundation
var cpass = 0, cfail = 0
func cok(_ c: Bool, _ n: String) { if c { cpass += 1 } else { cfail += 1; print("FAIL: \(n)") } }
@main struct CT { static func main() {
    let dir = NSTemporaryDirectory() + "sw1-config-tests-\(getpid())"
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    func load(_ json: String) -> Config {
        let p = dir + "/config.json"
        try? json.write(toFile: p, atomically: true, encoding: .utf8)
        return Config.load(path: p)
    }
    let none = Config.load(path: dir + "/missing.json")
    cok(!none.hasRemote && !none.hasAgents && none.boardURL == nil && !none.aiAbout && none.wrapUp == nil, "no file = every extra off")
    cok(none.session == "sw1" && none.newChatCommand == "claude", "no file = defaults")
    cok((none.features["remote"] as? Bool) == false && (none.features["agents"] as? Bool) == false, "no file = pages hide extras")
    cok(!load("not json").hasRemote, "bad JSON = extras off")
    cok(load(#"{"newChat":{"command":""}}"#).newChatCommand == "", "command \"\" = a plain shell")
    cok(load(#"{"newChat":{"command":"  aider  "}}"#).newChatCommand == "aider", "command is trimmed")
    cok(load(#"{"newChat":{}}"#).newChatCommand == "claude", "no command key = claude")
    cok(load(#"{"remote":{"ssh":"-oProxyCommand=x"}}"#).remoteSSH == nil, "ssh target starting with - is refused")
    cok(load(#"{"remote":{"ssh":"a b"}}"#).remoteSSH == nil, "ssh target with a space is refused")
    let r = load(#"{"remote":{"ssh":"me@studio-mac.local"}}"#)
    cok(r.remoteSSH == "me@studio-mac.local" && r.remoteName == "studio-mac", "remote name defaults to the short host")
    cok(r.isRemoteHost("Studio-Mac") && !r.isRemoteHost("other"), "remote host match by short name")
    cok(!load(#"{"agents":{"runsDir":"~/runs","onRemote":true}}"#).hasAgents, "agents on a remote Mac need remote.ssh")
    cok(load(#"{"agents":{"runsDir":"~/runs","boardUrl":"file:///etc/passwd"}}"#).boardURL == nil, "board link must be http(s)")
    cok(load(#"{"session":"bad name"}"#).session == "sw1" && load(#"{"session":"work"}"#).session == "work", "session name rule")
    cok(load(#"{"remote":{"ssh":"me@h;rm -rf x"}}"#).remoteSSH == nil, "ssh target with ; is refused")
    cok(load(#"{"remote":{"ssh":"h$(id)"}}"#).remoteSSH == nil && load(#"{"remote":{"ssh":"me@"}}"#).remoteSSH == nil, "ssh target with $() or no host is refused")
    let ip = load(#"{"remote":{"ssh":"me@192.168.1.5"}}"#)
    cok(ip.remoteSSH == "me@192.168.1.5" && ip.remoteName == "192.168.1.5" && !ip.isRemoteHost("192"), "an IP target keeps its whole address")
    cok(load(#"{"wrapUp":"save\rnow\u0007"}"#).wrapUp == "save now", "wrapUp loses control characters")
    cok(load(#"{"newChat":{"command":"claude\r"}}"#).newChatCommand == "claude", "command loses control characters")
    try? FileManager.default.removeItem(atPath: dir)
    print("config tests: \(cpass) pass, \(cfail) fail"); exit(cfail == 0 ? 0 : 1)
} }
