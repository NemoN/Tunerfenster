struct ServerConnectionDraft {
    enum Mode { case internalOnly, automatic, externalOnly }

    var mode: Mode
    var local = Connection(address: "", username: "", password: "")
    var remote = Connection(address: "", username: "", password: "", remoteAccess: true)

    init(primary: Connection = Connection(address: "", username: "", password: ""), external: Connection? = nil,
         inactive: Connection? = nil) {
        if primary.isRemote {
            mode = .externalOnly
            remote = primary
            if let inactive { local = inactive }
        } else {
            local = primary
            if let external {
                mode = .automatic
                remote = external
            } else {
                mode = .internalOnly
                if let inactive { remote = inactive }
            }
        }
    }

    var inactive: Connection? {
        switch mode {
        case .automatic: return nil
        case .internalOnly: return remote.address.isEmpty ? nil : remote
        case .externalOnly: return local.address.isEmpty ? nil : local
        }
    }

    var primary: Connection { mode == .externalOnly ? remote : local }
    var fallback: Connection? { mode == .automatic ? remote : nil }
}
