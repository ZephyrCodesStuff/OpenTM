import SwiftUI
import AppKit
import OpenTMClient

struct TargetEditorSheet: View {
    enum Mode {
        case add
        case edit(TargetRecord)
    }

    @Environment(\.dismiss) private var dismiss
    let mode: Mode
    let onSave: (TargetRecord) -> Void

    @State private var name: String = ""
    @State private var host: String = ""
    @State private var portText: String = "8530"
    @State private var type: TargetType = .decrTCP
    @State private var mac: String = ""
    @State private var serveDir: String = ""
    @State private var existingID: String?

    init(mode: Mode, onSave: @escaping (TargetRecord) -> Void) {
        self.mode = mode
        self.onSave = onSave
        if case .edit(let r) = mode {
            _name = State(initialValue: r.name)
            _host = State(initialValue: r.host)
            _portText = State(initialValue: String(r.port))
            _type = State(initialValue: r.type)
            _mac = State(initialValue: r.mac)
            _serveDir = State(initialValue: r.serveDir)
            _existingID = State(initialValue: r.id)
        }
    }

    private var isValid: Bool {
        !host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        UInt16(portText.trimmingCharacters(in: .whitespacesAndNewlines)) != nil
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("Connection") {
                    TextField("Display Name", text: $name, prompt: Text("e.g. DECR-1000A"))
                    TextField("Host / IP Address", text: $host, prompt: Text("192.168.1.50"))
                    Picker("Target Type", selection: $type) {
                        ForEach([TargetType.decrTCP, .cfwDEX]) { t in
                            Text(t.displayName).tag(t)
                        }
                    }
                    .onChange(of: type) { oldVal, newVal in
                        if portText == String(oldVal.defaultPort) {
                            portText = String(newVal.defaultPort)
                        }
                    }
                    TextField("Port", text: $portText)
                }

                Section("Optional") {
                    TextField("MAC Address (Wake-on-LAN)", text: $mac, prompt: Text("00:11:22:33:44:55"))
                    HStack {
                        TextField("Host /app_home/ Directory", text: $serveDir)
                        Button("Browse...") {
                            let panel = NSOpenPanel()
                            panel.canChooseFiles = false
                            panel.canChooseDirectories = true
                            if panel.runModal() == .OK, let url = panel.url {
                                serveDir = url.path
                            }
                        }
                    }
                }
            }
            .formStyle(.grouped)

            Divider()

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(existingID == nil ? "Add Target" : "Save") {
                    let cleanHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
                    let port = UInt16(portText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? type.defaultPort
                    let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    var rec: TargetRecord
                    if case .edit(let orig) = mode {
                        rec = orig
                    } else {
                        rec = TargetRecord()
                    }
                    rec.name = cleanName.isEmpty ? "\(cleanHost):\(port)" : cleanName
                    rec.host = cleanHost
                    rec.port = port
                    rec.type = type
                    rec.mac = mac.trimmingCharacters(in: .whitespacesAndNewlines)
                    rec.serveDir = serveDir.trimmingCharacters(in: .whitespacesAndNewlines)
                    onSave(rec)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!isValid)
            }
            .padding()
        }
        .frame(width: 480, height: 340)
    }
}
