import SwiftUI

struct ChannelManager: View {
    @ObservedObject var monitor: Monitor
    let name: String
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ChannelLibrary()
    @State private var channels = [Channel]()
    @State private var selected = ""
    @State private var newGroup = ""
    @State private var search = ""
    @State private var duplicates = false

    var body: some View {
        let groups = Dictionary(grouping: channels) { ChannelLibrary.variant($0).name }
        let visible = channels.filter {
            (!duplicates || (groups[ChannelLibrary.variant($0).name]?.count ?? 0) > 1)
                && (search.isEmpty || $0.name.localizedStandardContains(search))
        }
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L10n.text("channelManager")).font(.headline)
                Text(name).foregroundStyle(.secondary)
                Spacer()
                Toggle(L10n.text("channelBestVariant"), isOn: $draft.preferHD)
            }
            HStack {
                TextField(L10n.text("channelNewGroup"), text: $newGroup)
                Button { addGroup() } label: { Image(systemName: "plus") }
                    .disabled(newGroup.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .help(L10n.text("channelNewGroup"))
                Picker(L10n.text("tvChannelGroup"), selection: $selected) {
                    Text(L10n.text("guideAllChannels")).tag("")
                    ForEach(draft.groups) { group in Text(group.name).tag(group.id) }
                }
                Button {
                    draft.groups.removeAll { $0.id == selected }
                    selected = ""
                } label: { Image(systemName: "minus") }.disabled(selected.isEmpty)
                    .help(L10n.text("channelRemoveGroup"))
            }
            HStack {
                TextField(L10n.text("tvChannelListSearch"), text: $search)
                Toggle(L10n.text("channelDuplicates"), isOn: $duplicates)
            }
            Text(L10n.text("channelSortHelp")).font(.caption).foregroundStyle(.secondary)
            List {
                ForEach(visible, id: \.uuid) { channel in
                    HStack {
                        Image(systemName: "line.3.horizontal").foregroundStyle(.secondary)
                        Text(TVChannelRow(channel: channel).title(locale: L10n.language.locale))
                            .foregroundStyle(draft.hidden.contains(channel.uuid) ? .secondary : .primary)
                        Spacer()
                        if !selected.isEmpty {
                            Toggle(L10n.text("channelMember"), isOn: membership(channel.uuid))
                        }
                        Button {
                            if !draft.hidden.insert(channel.uuid).inserted { draft.hidden.remove(channel.uuid) }
                        } label: {
                            Image(systemName: draft.hidden.contains(channel.uuid) ? "eye.slash" : "eye")
                        }.buttonStyle(.borderless).help(L10n.text("channelVisibility"))
                    }
                }
                .onMove { offsets, target in
                    channels.move(fromOffsets: offsets, toOffset: target)
                    draft.order = channels.map(\.uuid)
                }
                .moveDisabled(!search.isEmpty || duplicates)
            }
            .scrollContentBackground(.hidden)
            .recordingPanel(fill: Color(nsColor: WorkspacePalette.canvas))
            HStack {
                Button(L10n.text("channelNumberOrder")) {
                    draft.order = []
                    loadOrder()
                }
                Spacer()
                Button(L10n.text("cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L10n.text("channelSave")) {
                    monitor.saveChannelLibrary(draft)
                    dismiss()
                }.buttonStyle(WorkspaceButtonStyle(prominent: true)).keyboardShortcut(.defaultAction)
            }.buttonStyle(WorkspaceButtonStyle())
        }.padding(18).frame(width: 650, height: 520)
        .background(Color(nsColor: WorkspacePalette.panel))
        .onAppear { draft = monitor.channelLibrary; loadOrder() }
    }

    private func loadOrder() {
        var order = ChannelLibrary()
        order.order = draft.order
        let rows = TVChannelRow.rows(channels: monitor.channels, choices: monitor.choices, group: "", tuners: monitor.tuners)
        channels = order.sorted(rows).map(\.channel)
    }

    private func addGroup() {
        let group = ChannelLibrary.Group(name: newGroup.trimmingCharacters(in: .whitespacesAndNewlines))
        draft.groups.append(group)
        selected = group.id
        newGroup = ""
    }

    private func membership(_ id: String) -> Binding<Bool> {
        Binding {
            draft.groups.first { $0.id == selected }?.members.contains(id) == true
        } set: { value in
            guard let index = draft.groups.firstIndex(where: { $0.id == selected }) else { return }
            if value { draft.groups[index].members.insert(id) }
            else { draft.groups[index].members.remove(id) }
        }
    }
}

struct ChannelPreferencesPanel: View {
    @ObservedObject var fleet: ServerFleet
    @State private var open = false
    @State private var layoutName = ""
    @AppStorage("preferredColumns") private var columns = 0

    var body: some View {
        let monitor = fleet.active
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button(L10n.text("channelManager")) { open = true }
                    .disabled(!monitor.connected)
                    .sheet(isPresented: $open) {
                        ChannelManager(monitor: monitor, name: fleet.activeNode.profile.label)
                    }
                Text(fleet.activeNode.profile.label).foregroundStyle(.secondary)
            }
            HStack {
                TextField(L10n.text("layoutName"), text: $layoutName)
                Button(L10n.text("layoutSave")) {
                    var library = monitor.channelLibrary
                    library.layouts.append(.init(name: layoutName, assignments: monitor.savedManual, columns: columns))
                    monitor.saveChannelLibrary(library)
                    layoutName = ""
                }.disabled(layoutName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !monitor.connected)
            }
            ForEach(monitor.channelLibrary.layouts) { item in
                HStack {
                    Text(item.name)
                    Spacer()
                    Button(L10n.text("layoutRestore")) {
                        fleet.setMode(.mosaic)
                        monitor.applyLayout(item)
                    }.disabled(!monitor.connected)
                    Button {
                        var library = monitor.channelLibrary
                        library.layouts.removeAll { $0.id == item.id }
                        monitor.saveChannelLibrary(library)
                    } label: { Image(systemName: "trash") }.help(L10n.text("layoutDelete"))
                }
            }
        }
    }
}
