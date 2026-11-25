// Mostra scrivania (17/11/2026), come il tastino in fondo a destra della barra di Windows.
// l'autore: l'angolo attivo di macOS "non ha lo stesso funzionamento, non puoi operare nel desktop perché se schiacci
// si aprono le ultime schede aperte". Qui le finestre non si spostano di lato: le app si nascondono davvero
// (NSRunningApplication.hide, nessun tasto simulato), e si può lavorare sulla scrivania finché non si riclicca.
// Secondo clic: tornano esattamente le app nascoste da qui, e davanti torna quella che era davanti.
//
// Dove sta il tasto (17/11, l'autore, dopo aver visto l'app del Dock: "non si può avere un elemento di UI tipo
// windows? un box riconoscibile?"): un riquadro di 30 punti in basso a destra, staccato di 8 punti dai bordi così
// non tocca l'angolo attivo della Nota rapida. Pannello che non si attiva: il clic non porta Pulsar davanti e non
// riattiva nessuna app nascosta. L'app del Dock resta come seconda via per chi la vuole.
// Prima ancora: nel Dock ("ok, va bene il dock", 17/11). Prima era una striscia nell'angolo in basso a destra,
// tolta lo stesso giorno: l'angolo di macOS è già della Nota rapida e una striscia sul bordo si tocca per sbaglio.
// Pulsar non ha icona nel Dock, quindi il tasto è l'app piccola "Mostra scrivania" (scrivania-dock/, dentro
// Pulsar.app/Contents/Helpers): si apre al clic, chiama pulsar://scrivania?alterna=1&da=dock e si chiude da sola.
//
// Il Finder è un caso a parte: se si nasconde, il primo clic sulla scrivania lo riattiva e le sue finestre tornano
// (è lo stesso difetto dell'angolo attivo). Le sue finestre allora si riducono nel Dock con l'Accessibilità, che
// Pulsar ha già, e tornano al secondo clic. Senza permesso il Finder si nasconde come le altre.
// Spenta di serie (funzioni facoltative, 06/11): da spenta il clic sull'app del Dock non fa niente.
import AppKit
import ApplicationServices

final class MostraScrivania {
    static let shared = MostraScrivania()
    /// L'app del Dock ha l'identificativo di Pulsar più ".scrivania" (scrivania-dock/Info.plist nella build dell'autore).
    static let idTasto = (Bundle.main.bundleIdentifier ?? "pulsar") + ".scrivania"

    var acceso: Bool {
        get { Impostazioni.bool(.mostraScrivania) }
        set {
            Impostazioni.set(newValue, .mostraScrivania)
            if newValue { avvia() } else { ferma() }
        }
    }

    /// L'app piccola da trascinare nel Dock, dentro il pacchetto di Pulsar.
    static var tasto: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/Mostra scrivania.app") }

    private var nascoste: [pid_t] = []
    private var finestreFinder: [AXUIElement] = []
    private var davanti: pid_t?
    /// L'ultima app davanti che non sia Pulsar né il tasto del Dock: quando si clicca il Dock, davanti c'è il tasto.
    private var ultimaDavanti: pid_t?
    private var osservatore: NSObjectProtocol?
    private var win: NSPanel?
    var attiva: Bool { !nascoste.isEmpty || !finestreFinder.isEmpty }

    func avvia() {
        guard osservatore == nil else { return }
        ultimaDavanti = NSWorkspace.shared.frontmostApplication.flatMap { Self.conta($0) ? $0.processIdentifier : nil }
        osservatore = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            if let a = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication, Self.conta(a) {
                self?.ultimaDavanti = a.processIdentifier
            }
        }
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false
        p.level = .statusBar
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        p.contentView = Riquadro { [weak self] in self?.alterna() }
        win = p
        posiziona()
        p.orderFrontRegardless()
        NotificationCenter.default.addObserver(self, selector: #selector(posiziona),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    @objc private func posiziona() {
        guard let f = NSScreen.screens.first?.frame, let w = win else { return }
        let l = Riquadro.lato, m = Riquadro.margine
        w.setFrame(NSRect(x: f.maxX - l - m, y: f.minY + m, width: l, height: l), display: true)
    }

    func ferma() {
        if attiva { riporta() }
        if let o = osservatore { NSWorkspace.shared.notificationCenter.removeObserver(o); osservatore = nil }
        win?.orderOut(nil); win = nil
        NotificationCenter.default.removeObserver(self, name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    /// Il Finder apre la cartella con l'app selezionata: l'autore la trascina nel Dock.
    func mostraTasto() {
        guard FileManager.default.fileExists(atPath: Self.tasto.path) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([Self.tasto])
    }

    private static func conta(_ a: NSRunningApplication) -> Bool {
        a.activationPolicy == .regular && a.bundleIdentifier != idTasto
            && a.processIdentifier != ProcessInfo.processInfo.processIdentifier
    }

    // MARK: nascondi e riporta

    func alterna() {
        // 17/11, misurato: un'app nascosta può ricomparire da sola (Claude mentre scrive una risposta). Se tutte quelle
        // nascoste da qui sono già tornate, il clic non "riporta" il niente: libera di nuovo la scrivania.
        let ancora = nascoste.contains { NSRunningApplication(processIdentifier: $0)?.isHidden == true }
        if attiva && !ancora && finestreFinder.isEmpty { nascoste = []; davanti = nil }
        attiva ? riporta() : nascondi()
    }

    private func nascondi() {
        davanti = ultimaDavanti
        var finder: NSRunningApplication?
        for app in NSWorkspace.shared.runningApplications where Self.conta(app) && !app.isHidden {
            if app.bundleIdentifier == "com.apple.finder" { finder = app; continue }
            // hide() può dire false anche quando l'app si nasconde (misurato con Chrome il 17/11): si segna sempre
            app.hide(); nascoste.append(app.processIdentifier)
        }
        if let finder {
            if AXIsProcessTrusted() { finestreFinder = riduci(finder.processIdentifier) }
            else { finder.hide(); nascoste.append(finder.processIdentifier) }
            // davanti resta il Finder, cioè la scrivania: i clic sulle icone non riportano niente
            finder.activate()
        }
        win?.contentView?.needsDisplay = true
    }

    private func riporta() {
        for pid in nascoste { NSRunningApplication(processIdentifier: pid)?.unhide() }
        for w in finestreFinder { AXUIElementSetAttributeValue(w, kAXMinimizedAttribute as CFString, kCFBooleanFalse) }
        if let d = davanti { NSRunningApplication(processIdentifier: d)?.activate() }
        nascoste = []; finestreFinder = []; davanti = nil
        win?.contentView?.needsDisplay = true
    }

    /// Riduce nel Dock le finestre aperte del Finder e le restituisce, per riaprirle dopo.
    private func riduci(_ pid: pid_t) -> [AXUIElement] {
        let app = AXUIElementCreateApplication(pid)
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &v) == .success,
              let finestre = v as? [AXUIElement] else { return [] }
        return finestre.filter { w in
            var m: CFTypeRef?
            AXUIElementCopyAttributeValue(w, kAXMinimizedAttribute as CFString, &m)
            if (m as? Bool) == true { return false }   // già ridotta: al ritorno resta com'era
            return AXUIElementSetAttributeValue(w, kAXMinimizedAttribute as CFString, kCFBooleanTrue) == .success
        }
    }
}

/// Il riquadro nell'angolo, in Carbone pieno (stile-lori 1 e 4b): grafite col bordo bianco all'8%, il segno delle
/// finestre impilate come l'icona; al passaggio sale di un tono; con le finestre nascoste diventa il pieno chiaro
/// delle scelte (#E9E6EC) col segno scuro, come un interruttore acceso.
private final class Riquadro: NSView {
    static let lato: CGFloat = 30, margine: CGFloat = 8
    private let clic: () -> Void
    private var sopra = false { didSet { needsDisplay = true } }
    init(clic: @escaping () -> Void) { self.clic = clic; super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self))
    }
    override func mouseEntered(with e: NSEvent) { sopra = true }
    override func mouseExited(with e: NSEvent) { sopra = false }
    override func mouseUp(with e: NSEvent) { clic() }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }

    private static func hex(_ v: Int, _ a: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: a)
    }

    override func draw(_ r: NSRect) {
        let acceso = MostraScrivania.shared.attiva
        let b = bounds.insetBy(dx: 0.5, dy: 0.5)
        let forma = NSBezierPath(roundedRect: b, xRadius: 9, yRadius: 9)
        // 21/11, l'autore: "mi urtano i contorni attorno alle nostre icone". Niente bordo: il riquadro si stacca col tono delle card
        // Carbone (#1C191D, la card Email che ha indicato), un tono sopra al passaggio.
        // 21/11 sera, l'autore: "vorrei la facessi chiara, scura quando è attivata". A riposo il chiaro delle scelte (#E9E6EC),
        // al passaggio un tono sotto, acceso il Carbone delle card (#1C191D): l'interruttore si legge al contrario di prima.
        // 21/11 dopo, l'autore: "a riposo deve essere scuro! quando attivato bianco" (su scrivania scura). Segue il tema: nei temi
        // scuri a riposo il colore delle card, acceso il chiaro delle scelte; nei temi chiari il contrario. Niente bordo.
        let riposo = NSColor(Volta.card), su = NSColor(Volta.card2), pieno = Theme.light ? NSColor(Volta.t1) : Self.hex(0xE9E6EC)
        (acceso ? pieno : (sopra ? su : riposo)).setFill(); forma.fill()
        // il segno: schermo velato in alto, due finestre scese in basso (stesse proporzioni dell'icona)
        let segno: NSColor = acceso ? (Theme.light ? NSColor(Volta.body) : Self.hex(0x121013)) : NSColor(Volta.t1).withAlphaComponent(0.85)
        let s = bounds.width / 512
        func piano(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ rr: CGFloat, _ a: CGFloat) {
            segno.withAlphaComponent(segno.alphaComponent * a).setFill()
            // le coordinate dell'icona hanno l'origine in alto: si girano
            NSBezierPath(roundedRect: NSRect(x: x * s, y: (512 - y - h) * s, width: w * s, height: h * s), xRadius: rr * s, yRadius: rr * s).fill()
        }
        piano(104, 112, 304, 196, 28, 0.34)
        piano(140, 262, 232, 66, 18, 0.62)
        piano(168, 312, 176, 84, 20, 1)
    }
}
