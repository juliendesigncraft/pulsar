// Barra pulita quando registri (16/11/2026).
// l'autore, dopo macOS 27: la freccia « di sistema nasconde già le icone in più, la Barra pulita fissa le dava fastidio.
// Scelta sua: "Solo quando registri". La barra si pulisce da sola mentre lo schermo è registrato o condiviso e torna
// com'era quando la registrazione finisce. Il resto del tempo Pulsar non tocca la barra e la freccia « fa il suo lavoro.
//
// Come si capisce che si sta registrando (misurato il 17/11 con una registrazione vera dell'autore da Cmd+Shift+5):
// - mentre si sceglie cosa registrare c'è la barra degli strumenti di Istantanea schermo (proprietario "Screenshot",
//   livello 1499, alta 90) più due finestre "screencapture" a schermo intero, una chiamata "touchshield";
// - appena parte la registrazione la barra sparisce e restano una finestra "screencapture" senza nome (livello 1498)
//   e una "Screenshot" a schermo intero (livello 24); a riposo non c'è nessuna delle due.
// Prima (16/11) si guardava la finestra "StatusIndicator" del Window Server: sbagliato, perché la accende anche
// il mixer di Pulsar quando ascolta l'audio delle app, e la barra restava chiusa sempre.
// Due letture di fila positive prima di dire "registra", così uno screenshot al volo non chiude la barra.
import AppKit

enum BarraRegistrazione {
    /// L'interruttore "Barra pulita quando registri" (spento se mancante).
    static var acceso: Bool {
        get { Impostazioni.bool(.barraQuandoRegistri) }
        set { Impostazioni.set(newValue, .barraQuandoRegistri) }
    }

    private static var positivi = 0

    /// Lo strumento di Cmd+Shift+5 sta registrando? (chiamata una volta al secondo dal controllo in main.swift)
    static func inCorso() -> Bool {
        positivi = registrazioneVisibile() ? positivi + 1 : 0
        return positivi >= 2
    }

    private static func registrazioneVisibile() -> Bool {
        let l = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]) ?? []
        func chi(_ w: [String: Any]) -> String { w[kCGWindowOwnerName as String] as? String ?? "" }
        func nome(_ w: [String: Any]) -> String { w[kCGWindowName as String] as? String ?? "" }
        func livello(_ w: [String: Any]) -> Int { w[kCGWindowLayer as String] as? Int ?? 0 }
        let sceglie = l.contains { chi($0) == "Screenshot" && livello($0) >= 1499 }   // barra degli strumenti aperta
        let cattura = l.contains { chi($0) == "screencapture" && nome($0).isEmpty && livello($0) >= 1498 }
        let velo = l.contains { chi($0) == "Screenshot" && livello($0) < 1000 }
        return cattura && velo && !sceglie
    }
}
