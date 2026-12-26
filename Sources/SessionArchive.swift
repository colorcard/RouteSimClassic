import Foundation

// Only durable simulation state is carried across a file open. Console history,
// login state and pending input deliberately stay in their original windows.
struct SessionArchive:Codable,Equatable {
    let startup:IniSections
    let archives:IniSections?
    let leases:[String:[UInt32:UInt32]]
    let rows:[String:[String]]
    let cursor:[String:UInt32]
    init(_ cli:ClassicCLI) {
        startup=cli.startup
        archives=cli.archives.isEmpty ? nil : cli.archives
        leases=cli.natState.leases;rows=cli.natState.rows;cursor=cli.natState.cursor
    }
    func restore(_ cli:ClassicCLI) {
        cli.archives=archives ?? [:]
        cli.startup=startup;cli.natState.leases=leases;cli.natState.rows=rows;cli.natState.cursor=cursor
    }
    var encoded:String? {
        if startup.isEmpty && archives?.isEmpty != false && leases.isEmpty && rows.isEmpty && cursor.isEmpty {return nil}
        return (try? JSONEncoder().encode(self))?.base64EncodedString()
    }
    static func decode(_ blob:String?) -> SessionArchive? {
        guard let blob,let data=Data(base64Encoded:blob) else {return nil}
        return try? JSONDecoder().decode(Self.self,from:data)
    }
}
extension RouteSim {
    func currentDocument()->Data {
        var d=board.model
        d.archive=SessionArchive(engine).encoded
        return d.encoded()
    }
}
