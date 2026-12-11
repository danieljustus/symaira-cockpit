import SwiftUI
import SymCockpitCore
import SymairaTheme
import UniformTypeIdentifiers

@MainActor
struct BLEExplorerCard: View {
    let model: BluetoothModel
    @State private var filter = ""
    @State private var duration = 5

    var body: some View {
                GroupBox {

            if model.offers("ble.scan") {
                authorization
                SymairaFormDivider()
                scanControls
                scanResults
                gattDetails
            } else {
                SymairaFormRow(L("Scanning Unavailable"), description: L("This agent does not offer Bluetooth LE scans."))
            }
                } label: {
            Text(L("Bluetooth Low Energy"))
                .symairaText(.sectionLabel)
                .accessibilityAddTraits(.isHeader)
        }
    }

    @ViewBuilder
    private var authorization: some View {
        switch model.bleSession {
        case .idle, .loading:
            ProgressView(L("Checking Bluetooth access…"))
        case .failed(let message):
            SymairaFormRow(L("Bluetooth Access Unavailable"), description: message) {
                Button(L("Retry")) { Task { await model.refreshSession() } }.symairaButtonStyle(.secondary)
            }
        case .loaded:
            switch model.access {
            case .granted:
                SymairaFormRow(L("Bluetooth Access")) { SymairaStatusLabel(L("Granted"), tone: .positive) }
            case .notDetermined:
                SymairaFormRow(L("Bluetooth Access"), description: L("macOS may ask for permission when you start a scan."))
            case .denied:
                SymairaFormRow(L("Bluetooth Access Denied"), description: L("Allow Cockpit in Privacy & Security to scan.")) {
                    DeviceSettingsLink(L("Open Bluetooth Privacy"), pane: "com.apple.preference.security?Privacy_Bluetooth")
                }
            case .restricted:
                SymairaFormRow(L("Bluetooth Access Restricted"), description: L("macOS restricts Bluetooth access for Cockpit."))
            case .unknown:
                SymairaFormRow(
                    L("Bluetooth Access"),
                    description: L("Permission status is unavailable. macOS may ask when you start a scan.")
                )
            }
        }
    }

    private var scanControls: some View {
        VStack(spacing: 0) {
            SymairaFormRow(L("Scan Filter"), description: L("Optional name, service or device identifier.")) {
                TextField(L("All nearby devices"), text: $filter)
                    .textFieldStyle(.symaira)
                    .accessibilityLabel(L("Scan Filter"))
                    .frame(idealWidth: 180)
            }
            SymairaFormRow(L("Scan Duration")) {
                Picker(L("Scan Duration"), selection: $duration) {
                    ForEach([3, 5, 10, 15], id: \.self) { seconds in
                        Text(L("%d seconds", seconds)).tag(seconds)
                    }
                }
                .labelsHidden()
                Button(L("Scan Nearby Devices")) {
                    Task { await model.startScan(seconds: duration, filter: filter) }
                }
                .symairaButtonStyle(.secondary)
            }
        }
        .disabled(!model.canScan)
    }

    @ViewBuilder
    private var scanResults: some View {
        switch model.scan {
        case .idle:
            EmptyView()
        case .scanning(let seconds):
            ProgressView(L("Scanning nearby devices for %d seconds…", seconds))
                .padding(.vertical, SymairaSpacing.small)
        case .failed(let message):
            SymairaNotice(message: message, tone: .critical)
        case .finished(let result):
            SymairaFormDivider()
            if result.devices.isEmpty {
                let message = result.totalSeen > 0
                    ? L("Try a different filter or clear it and scan again.")
                    : L("Bring a device into range and make it discoverable, then scan again.")
                SymairaFormRow(L("No Matching Devices"), description: message)
            } else {
                SymairaFormRow(L("Scan Results"), description: L("%d of %d devices shown", result.shown, result.totalSeen))
                ForEach(result.devices) { device in
                    advertisementRow(device)
                }
            }
        }
    }

    private func advertisementRow(_ device: BleAdvertisement) -> some View {
        let connected = model.isConnected(device.id)
        let canDiscover = model.offers("ble.services") && (device.connectable != false || connected)
        let canDisconnect = model.offers("ble.disconnect") && connected
        let details = [device.id, device.rssi.map { "\($0) dBm" }, connected ? L("Connected") : nil]
            .compactMap { $0 }.joined(separator: " · ")
        return SymairaFormRow(device.name ?? L("Unnamed Device"), description: details) {
            if canDiscover {
                Button(L("Discover Services")) { discover(device) }
                    .symairaButtonStyle(.secondary)
                    .disabled(model.radioIsBusy || model.access.blocksRadioActions)
            } else {
                SymairaStatusLabel(L("Discovery Unavailable"), tone: .neutral)
            }
            if canDisconnect {
                Button(L("Disconnect")) { disconnect(device.id) }
                    .symairaButtonStyle(.secondary)
                    .disabled(model.radioIsBusy)
            }
        }
        .contextMenu {
            if canDiscover {
                Button(L("Discover Services")) { discover(device) }
                    .disabled(model.radioIsBusy || model.access.blocksRadioActions)
            }
            if canDisconnect {
                Button(L("Disconnect")) { disconnect(device.id) }.disabled(model.radioIsBusy)
            }
        }
    }

    private func discover(_ device: BleAdvertisement) {
        Task { await model.loadServices(device.id) }
    }

    private func disconnect(_ id: String) {
        Task { await model.disconnect(id) }
    }

    @ViewBuilder
    private var gattDetails: some View {
        switch model.gatt {
        case .idle:
            EmptyView()
        case .loading:
            ProgressView(L("Connecting and discovering services…"))
        case .failed(let message):
            SymairaNotice(message: message, tone: .critical)
        case .loaded(let gatt):
            SymairaFormDivider()
            SymairaFormRow(L("Services"), description: gatt.deviceId) {
                if model.isConnected(gatt.deviceId), model.offers("ble.disconnect") {
                    Button(L("Disconnect")) { disconnect(gatt.deviceId) }
                        .symairaButtonStyle(.secondary)
                        .disabled(model.radioIsBusy)
                }
            }
            if gatt.services.isEmpty {
                SymairaFormRow(L("No Services"), description: L("The device did not report any services."))
            }
            ForEach(gatt.services) { service in
                SymairaFormRow(service.uuid, description: service.characteristics.isEmpty ? L("No characteristics.") : nil)
                ForEach(service.characteristics) { characteristic in
                    BLECharacteristicRow(
                        device: gatt.deviceId, service: service.uuid, characteristic: characteristic, model: model
                    )
                    .id(BleReading.key(device: gatt.deviceId, service: service.uuid, characteristic: characteristic.uuid))
                }
            }
        }
    }
}

@MainActor
private struct BLECharacteristicRow: View {
    let device: String
    let service: String
    let characteristic: BleCharacteristic
    let model: BluetoothModel
    @State private var isEditing = false
    @State private var hex = ""

    private var key: String { BleReading.key(device: device, service: service, characteristic: characteristic.uuid) }
    private var allowed: Bool { !model.radioIsBusy && !model.access.blocksRadioActions }
    private var canRead: Bool { characteristic.canRead && model.offers("ble.read") }
    private var canWrite: Bool { characteristic.canWrite && model.offers("ble.write") }

    var body: some View {
        SymairaFormRow(characteristic.uuid, description: description) {
            if canRead {
                Button(L("Read Value"), action: read).symairaButtonStyle(.secondary).disabled(!allowed)
            }
            if canWrite {
                Button(isEditing ? L("Close Write Field") : L("Prepare Write")) { isEditing.toggle() }
                    .symairaButtonStyle(.secondary)
                    .disabled(!allowed)
            }
        }
        .contextMenu {
            if canRead { Button(L("Read Value"), action: read).disabled(!allowed) }
            if canWrite { Button(L("Prepare Write")) { isEditing = true }.disabled(!allowed) }
        }
        if model.busy == key {
            ProgressView(L("Reading characteristic…"))
        }
        if let value = model.readings[key] {
            Text(value.length == 0 ? L("Empty Value") : value.valueHex)
                .symairaText(.monoSmall)
                .textSelection(.enabled)
        }
        if isEditing {
            let valid = BluetoothModel.normalizedHex(hex) != nil
            SymairaFormRow(
                L("Hex Value"),
                description: characteristic.writesWithResponse
                    ? L("Enter 1 to 512 bytes.")
                    : L("Enter 1 to 512 bytes. This characteristic sends no acknowledgement.")
            ) {
                TextField("01 ff 0a", text: $hex)
                    .textFieldStyle(.symaira)
                    .accessibilityLabel(L("Hex Value"))
                Button(L("Review Write")) {
                    Task {
                        await model.requestWrite(device: device, service: service, characteristic: characteristic, hex: hex)
                    }
                }
                .symairaButtonStyle(.secondary)
                .disabled(!valid)
            }
            .disabled(!allowed)
            if !valid && !hex.isEmpty { Text(L("Use complete hexadecimal byte pairs.")).symairaText(.caption) }
        }
    }

    private var description: String {
        if !canRead && !canWrite { return L("Read and write unavailable.") }
        return characteristic.properties.map { $0.replacingOccurrences(of: "_", with: " ") }.joined(separator: " · ")
    }

    private func read() {
        Task { await model.read(device: device, service: service, characteristic: characteristic.uuid) }
    }
}

@MainActor
struct BLEActivityCard: View {
    let model: BluetoothModel
    @State private var exportedFile: BLELogDocument?
    @State private var exportName = ""
    @State private var showsExporter = false
    @State private var exportFailure: String?

    var body: some View {
                GroupBox {

            if !model.offers("ble.log") && !model.offers("ble.export") {
                SymairaFormRow(L("Log Unavailable"), description: L("This agent does not offer BLE session logs."))
            } else {
                logControls
                if model.offers("ble.log") { entries }
                if model.isExporting { ProgressView(L("Preparing BLE export…")) }
                if let exportFailure { SymairaNotice(message: exportFailure, tone: .critical) }
            }
                } label: {
            Text(L("BLE Activity"))
                .symairaText(.sectionLabel)
                .accessibilityAddTraits(.isHeader)
        }
        .fileExporter(
            isPresented: $showsExporter, document: exportedFile,
            contentTypes: [exportedFile?.type ?? .json], defaultFilename: exportName
        ) { result in
            if case .failure(let error) = result {
                exportFailure = L("The BLE log could not be saved. %@", error.localizedDescription)
            }
            exportedFile = nil
        } onCancellation: {
            exportedFile = nil
        }
    }

    private var logControls: some View {
        SymairaFormRow(L("Session Log"), description: L("Exports include raw bytes from the session.")) {
            if model.offers("ble.log") {
                Button(L("Refresh Log")) { Task { await model.loadLog() } }
                    .symairaButtonStyle(.secondary)
                    .disabled(model.radioIsBusy || model.log == .loading)
            }
            if model.offers("ble.export") {
                Menu(L("Export Log")) {
                    Button(L("Export CSV")) { export(.csv) }
                    Button(L("Export JSON")) { export(.json) }
                }
                .disabled(model.isExporting || model.radioIsBusy)
            }
        }
    }

    @ViewBuilder
    private var entries: some View {
        switch model.log {
        case .idle:
            EmptyView()
        case .loading:
            ProgressView(L("Loading BLE activity…"))
        case .failed(let message):
            SymairaNotice(message: message, tone: .critical)
        case .loaded(let log):
            if log.entries.isEmpty {
                SymairaFormRow(L("No Activity Yet"), description: L("Start a scan or interact with a device to see its activity."))
            } else {
                let recent = log.entries.suffix(8).reversed()
                ForEach(recent) { entry in
                    SymairaFormDivider()
                    SymairaFormRow(
                        entry.kind.replacingOccurrences(of: "_", with: " ").capitalized, description: entryDetail(entry)
                    ) {
                        Text(entry.date, style: .time).symairaText(.caption).monospacedDigit()
                    }
                }
                if log.count > recent.count {
                    Text(L("Showing the latest %d of %d entries. Export the full session log.", recent.count, log.count))
                        .symairaText(.caption)
                }
            }
        }
    }

    private func entryDetail(_ entry: BleLogEntry) -> String {
        [entry.deviceId, entry.service, entry.characteristic, entry.valueHex, entry.detail]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func export(_ format: BleExportFormat) {
        exportFailure = nil
        Task {
            guard let export = await model.export(format) else { return }
            exportedFile = BLELogDocument(data: export.data, type: format == .csv ? .commaSeparatedText : .json)
            exportName = export.suggestedName
            showsExporter = true
        }
    }
}

private struct BLELogDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json, .commaSeparatedText] }

    let data: Data
    let type: UTType

    init(data: Data, type: UTType) {
        self.data = data
        self.type = type
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.init(data: data, type: configuration.contentType)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

@MainActor
struct CockpitInputCard: View {
    let model: InputModel

    var body: some View {
        SymairaPageState(state: model.status.devicePageState, loading: L("Loading input settings…"), retry: {
            Task { await model.refresh() }
        }) { status in
                        GroupBox {

                let finder = status.finderCut
                SymairaFormRow(L("Finder Cut"), description: L("Use ⌘X to cut selected files in Finder.")) {
                    Toggle(L("Finder Cut"), isOn: Binding(get: { finder.enabled }, set: { enabled in
                        Task { await model.setFinderCut(enabled) }
                    }))
                    .toggleStyle(.switch).tint(SymairaTokens.selected)
                    .labelsHidden()
                    .disabled(model.isSwitching || (!finder.hasAccess && !finder.enabled))
                }
                SymairaFormDivider()
                accessibility(finder)
                SymairaFormDivider()
                SymairaFormRow(L("Haptic Feedback"), description: status.haptics.state.explanation) {
                    Button(L("Test Feedback")) { Task { await model.testHaptics() } }
                        .symairaButtonStyle(.secondary)
                        .disabled(model.isTesting)
                }
                if model.isTesting { ProgressView(L("Testing haptics and sound…")) }
                if let result = model.testResult {
                    SymairaFormRow(L("Haptics"), description: result.haptic.detail) { channelStatus(result.haptic) }
                    SymairaFormRow(L("Sound"), description: result.sound.detail) { channelStatus(result.sound) }
                }
                if let failure = model.failure {
                    SymairaNotice(message: failure, tone: .critical)
                }
                        } label: {
                Text(L("Input"))
                    .symairaText(.sectionLabel)
                    .accessibilityAddTraits(.isHeader)
            }
        }
    }

    private func accessibility(_ finder: InputFinderCut) -> some View {
        SymairaFormRow(L("Accessibility"), description: finder.hasAccess
            ? (finder.secureInputActive ? L("Secure input is active. Finder Cut is temporarily paused.") : nil)
            : L("Allow Cockpit in Privacy & Security to enable Finder Cut.")
        ) {
            SymairaStatusLabel(finder.hasAccess ? L("Granted") : L("Required"), tone: finder.hasAccess ? .positive : .warning)
            if !finder.hasAccess {
                DeviceSettingsLink(
                    L("Open Accessibility Privacy"), pane: "com.apple.preference.security?Privacy_Accessibility"
                )
            }
        }
    }

    private func channelStatus(_ channel: InputChannel) -> some View {
        let title = switch channel.status {
        case "ok": L("Test Completed")
        case "skipped_disabled": L("Disabled")
        case "failed", "actuation_failed": L("Test Failed")
        default: L("Unavailable")
        }
        return SymairaStatusLabel(title, tone: channel.status == "ok" ? .positive : .warning)
    }
}
