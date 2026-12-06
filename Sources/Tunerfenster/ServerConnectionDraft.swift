struct ServerConnectionDraft {
    enum Mode { case internalOnly, automatic, externalOnly }

    var mode: Mode
    var local = Connection(address: "", username: "", password: "")
    var remote = Connection(address: "", username: "", password: "", remoteAccess: true)

    init(primary: Connection = Connection(address: "", username: "", password: ""), external: Connection? = nil) {
        if primary.isRemote {
            mode = .externalOnly
            remote = primary
        } else {
            local = primary
            if let external {
                mode = .automatic
                remote = external
            } else {
                mode = .internalOnly
            }
        }
    }

    var primary: Connection { mode == .externalOnly ? remote : local }
    var fallback: Connection? { mode == .automatic ? remote : nil }
}
