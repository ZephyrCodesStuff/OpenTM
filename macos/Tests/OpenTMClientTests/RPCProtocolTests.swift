import Foundation
import Testing
@testable import OpenTMClient

@Suite("OpenTM RPC Protocol")
struct RPCProtocolTests {
    @Test("TargetRecord encodes 64-bit reset values as strings and matches target_record_codec")
    func targetRecordEncoding() {
        let rec = TargetRecord(
            id: "6f1c7b2e-1111-2222-3333-444444444444",
            name: "decr",
            host: "10.0.0.5",
            port: 8530,
            type: .decrTCP,
            mac: "00:11:22:33:44:55",
            serveDir: "/tmp/app_home",
            resetMode: 3,
            resetBootValue: 81,
            resetBootMask: 17
        )

        let json = rec.toRPCJSON()
        #expect(json["id"]?.stringValue == "6f1c7b2e-1111-2222-3333-444444444444")
        #expect(json["name"]?.stringValue == "decr")
        #expect(json["host"]?.stringValue == "10.0.0.5")
        #expect(json["port"]?.intValue == 8530)
        #expect(json["type"]?.stringValue == "PS3_DEH_TCP")
        #expect(json["reset_boot_value"]?.stringValue == "81")
        #expect(json["reset_boot_mask"]?.stringValue == "17")
        #expect(json["timeouts"]?["connect"]?.intValue == 30000)
    }

    @Test("Parses RPC reply envelopes")
    func parseReply() throws {
        let okLine = #"{"id":7,"ok":true,"result":{"requested":"/dev_hdd0/"}}"#.data(using: .utf8)!
        let msg = try RPCMessage.parse(line: okLine)
        guard case .reply(let id, let ok, let result, let error) = msg else {
            Issue.record("Expected reply")
            return
        }
        #expect(id == 7)
        #expect(ok == true)
        #expect(result?["requested"]?.stringValue == "/dev_hdd0/")
        #expect(error == nil)

        let errLine = #"{"id":8,"ok":false,"error":"no open target named 'decr'"}"#.data(using: .utf8)!
        let errMsg = try RPCMessage.parse(line: errLine)
        guard case .reply(let eid, let eok, _, let eerr) = errMsg else {
            Issue.record("Expected error reply")
            return
        }
        #expect(eid == 8)
        #expect(eok == false)
        #expect(eerr == "no open target named 'decr'")
    }

    @Test("Parses directory and processes events")
    func parseEvents() throws {
        let dirLine = #"{"event":"directory","target":"decr","params":{"path":"/dev_hdd0/","entries":[{"name":"game","dir":true,"size":0,"mode":16895,"ctime":0,"atime":0,"mtime":0}]}}"#.data(using: .utf8)!
        let dirMsg = try RPCMessage.parse(line: dirLine)
        guard case .event(.directory(let target, let path, let entries)) = dirMsg else {
            Issue.record("Expected directory event")
            return
        }
        #expect(target == "decr")
        #expect(path == "/dev_hdd0/")
        #expect(entries.count == 1)
        #expect(entries[0].name == "game")
        #expect(entries[0].dir == true)
        #expect(entries[0].permissionsOctal == "0777")

        let procLine = #"{"event":"processes","target":"decr","params":{"processes":[{"pid":"0x1010400","path":"/dev_hdd0/game/TEST/USRDIR/EBOOT.BIN","ppu_threads":4,"spu_threads":2,"local_memory":1048576,"remain_memory":524288}]}}"#.data(using: .utf8)!
        let procMsg = try RPCMessage.parse(line: procLine)
        guard case .event(.processes(let pt, let procs)) = procMsg else {
            Issue.record("Expected processes event")
            return
        }
        #expect(pt == "decr")
        #expect(procs.count == 1)
        #expect(procs[0].pid == "0x1010400")
        #expect(procs[0].displayName == "EBOOT.BIN")
        #expect(procs[0].ppuThreads == 4)
    }

    @Test("Parses kernel objects event and decodes PPU threads")
    func parseObjectsEvent() throws {
        let line = #"{"event":"objects","target":"decr","params":{"kind":"threads","pid":"0x1010400","items":[{"id":"0x10001","name":"main","priority":1001,"base_priority":1001,"state":2,"state_name":"RUN","stack_addr":"0xd0010000","stack_size":65536}]}}"#.data(using: .utf8)!
        let msg = try RPCMessage.parse(line: line)
        guard case .event(.objects(let target, let kind, let pid, let items)) = msg else {
            Issue.record("Expected objects event")
            return
        }
        #expect(target == "decr")
        #expect(kind == .threads)
        #expect(pid == "0x1010400")
        let threads: [PPUThreadInfo] = RPCEvent.decodeArray(from: .array(items))
        #expect(threads.count == 1)
        #expect(threads[0].name == "main")
        #expect(threads[0].stateName == "RUN")
    }

    @Test("TargetDiscovery builds valid DECI3 0x0010 probe frames and expands CIDR")
    func targetDiscoveryHelpers() throws {
        let decrFrame = TargetDiscovery.makeProbeFrame(for: .decrTCP)
        #expect(decrFrame.count == 20)
        #expect([UInt8](decrFrame.prefix(2)) == [0x30, 0x10])
        #expect([UInt8](decrFrame[8..<10]) == [0x48, 0x4D]) // "HM"

        let dexFrame = TargetDiscovery.makeProbeFrame(for: .cfwDEX)
        #expect(dexFrame.count == 20)
        #expect([UInt8](dexFrame[8..<10]) == [0x4D, 0x54]) // "MT"

        let single = try TargetDiscovery.expandCIDR("192.168.1.42")
        #expect(single == ["192.168.1.42"])

        let slash24 = try TargetDiscovery.expandCIDR("192.168.1.0/24")
        #expect(slash24.count == 254)
        #expect(slash24.first == "192.168.1.1")
        #expect(slash24.last == "192.168.1.254")
    }
}
