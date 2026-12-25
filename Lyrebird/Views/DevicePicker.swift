import SwiftUI

struct DevicePicker: View {
    @Environment(AppModel.self) private var model
    @State private var open = false

    var body: some View {
        Button("Devices", systemImage: model.playingElsewhere == nil ? "hifispeaker.2" : "hifispeaker.2.fill") {
            open.toggle()
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.press)
        .foregroundStyle(model.playingElsewhere == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
        .help("Play on another device")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            DeviceMenu()
                .environment(model)
        }
    }
}

struct DeviceMenu: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Play On")
                    .font(.headline)
                Spacer()
                if model.isLoadingDevices {
                    ProgressView().controlSize(.small)
                } else {
                    Button("Refresh", systemImage: "arrow.clockwise") { Task { await model.loadDevices() } }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.press)
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 4)

            if model.devices.isEmpty, !model.isLoadingDevices {
                Text(model.lastFailure ?? "Open Spotify on a phone, speaker or TV and it appears here.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10)
            }

            ForEach(model.devices) { device in
                DeviceRow(device: device)
            }
        }
        .padding(10)
        .frame(width: 280)
        .task { await model.loadDevices() }
    }
}

struct DeviceRow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduce
    var device: ConnectDevice
    @State private var hovering = false

    private var isThisMac: Bool { device.name == SoloistEngine.deviceName }

    var body: some View {
        Button {
            Task { await model.transfer(to: device) }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: isThisMac ? "macstudio" : device.symbol)
                    .frame(width: 22)
                    .foregroundStyle(device.isActive == true ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                VStack(alignment: .leading, spacing: 0) {
                    Text(isThisMac ? "This Mac" : device.name)
                        .lineLimit(1)
                    if isThisMac {
                        Text("Lyrebird")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if device.isActive == true {
                    Image(systemName: "waveform")
                        .symbolEffect(
                            .variableColor.iterative,
                            isActive: !reduce && (model.player.isPlaying || model.playingElsewhere != nil)
                        )
                        .foregroundStyle(.tint)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .contentShape(.rect)
            .glassEffect(hovering ? .regular.interactive() : .identity, in: .rect(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .disabled(device.deviceID == nil || device.isRestricted == true)
        .onHover { hovering = $0 }
        .animation(Motion.hover, value: hovering)
    }
}

struct ElsewhereBanner: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        VStack {
            if let device = model.playingElsewhere {
                ElsewhereCapsule(device: device)
                    .transition(
                        reduce
                            ? .opacity
                            : .asymmetric(
                                insertion: AnyTransition(Rise()).animation(Motion.swap),
                                removal: AnyTransition(Rise()).animation(Motion.exit)
                            ))
            }
        }
        .animation(Motion.swap, value: model.playingElsewhere?.name)
    }
}

struct ElsewhereCapsule: View {
    @Environment(AppModel.self) private var model
    var device: ConnectDevice

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: device.symbol)
                .foregroundStyle(.tint)
            Text("Playing on \(device.name)")
                .font(.callout.weight(.medium))
                .lineLimit(1)
            Button("Play Here") { Task { await model.playHere() } }
                .buttonStyle(.glassProminent)
                .controlSize(.small)
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .glassEffect(.regular.interactive(), in: .capsule)
    }
}
