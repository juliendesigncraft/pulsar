// Il ventaglio dal bordo (29/11/2026): le finestre del Mac che spuntano da un bordo dello schermo, dentro Rowline.
// Porti il mouse sul bordo scelto dello schermo, ti fermi un attimo: esce un pannello di vetro Carbone con una pillola per
// ogni finestra aperta (anche quelle ridotte nel Dock). Passando su una pillola compare l'anteprima vera della finestra
// (permesso Registrazione schermo), con un clic la finestra viene davanti. Spento di serie (regola di Pulsar: funzioni
// facoltative); si accende dalla pagina Rowline delle impostazioni.
// Limiti onesti: macOS dà ad Accessibilità solo le finestre della Scrivania attiva (più quelle ridotte): le finestre delle
// altre Scrivanie non compaiono. Prova senza mouse: comando "bordo:apri" / "bordo:chiudi" sulla notifica di Rowline.
import AppKit
import SwiftUI
import ScreenCaptureKit

enum LatoBordo: String, CaseIterable { case sinistra, destra
    var titolo: String { self == .sinistra ? T("Sinistra", "Left") : T("Destra", "Right") }
}

/// Una riga del ventaglio: copie semplici, l'elemento AX resta nel Bordo.
struct VoceBordo: Identifiable, Equatable {
    let id: CGWindowID
    let app: String
    let titolo: String
    let bundle: String
    let pid: pid_t
    let ridotta: Bool
    let inFila: Bool
    static func == (a: VoceBordo, b: VoceBordo) -> Bool { a.id == b.id && a.titolo == b.titolo && a.ridotta == b.ridotta }
}

final class Bordo: ObservableObject {
    static let shared = Bordo()

    @Published var acceso: Bool = Archivio.d.bool(forKey: "bordo") {
        didSet { Archivio.d.set(acceso, forKey: "bordo"); acceso ? avvia() : ferma() }
    }
    @Published var lato: LatoBordo = LatoBordo(rawValue: Archivio.d.string(forKey: "bordoLato") ?? "") ?? .sinistra {
        didSet { Archivio.d.set(lato.rawValue, forKey: "bordoLato"); chiudi() }
    }
    @Published var voci: [VoceBordo] = []
    @Published var sopra: CGWindowID?
    @Published var anteprime: [CGWindowID: NSImage] = [:]

    private var elementi: [CGWindowID: AXUIElement] = [:]
    private var monitor: [Any] = []
    private var attesa: DispatchWorkItem?
    private var finestra: PannelloFinestra?
    private var foto: PannelloFinestra?
    private var schermo: NSScreen?
    private var ascolta = false

    /// Da Pulsar all'avvio di Rowline: il ventaglio parte solo se acceso; il comando di prova si ascolta sempre.
    func prepara() {
        if !ascolta {
            ascolta = true
            DistributedNotificationCenter.default().addObserver(forName: Archivio.notificaComando, object: nil, queue: .main) { [weak self] n in
                guard let c = n.object as? String else { return }
                if c == "bordo:apri" { self?.apri(su: NSScreen.main) }
                if c == "bordo:chiudi" { self?.chiudi() }
            }
        }
        if acceso { avvia() }
    }

    func avvia() {
        guard monitor.isEmpty else { return }
        // il movimento del mouse da fuori arriva senza permessi in più (solo i tasti chiedono Accessibilità)
        if let g = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: { [weak self] _ in self?.mosso() }) { monitor.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved], handler: { [weak self] e in self?.mosso(); return e }) { monitor.append(l) }
    }

    func ferma() {
        monitor.forEach { NSEvent.removeMonitor($0) }; monitor = []
        attesa?.cancel(); chiudi()
    }

    // MARK: Il bordo

    private func mosso() {
        let p = NSEvent.mouseLocation
        if let f = finestra, f.isVisible {
            // resta aperto finché il mouse è sul pannello, sull'anteprima o sulla striscia del bordo
            let dentro = f.frame.insetBy(dx: -24, dy: -24).contains(p) || (foto?.isVisible == true && foto!.frame.contains(p)) || sulBordo(p) != nil
            if !dentro { chiudi() }
            return
        }
        guard acceso, let s = sulBordo(p) else { attesa?.cancel(); attesa = nil; return }
        guard attesa == nil else { return }
        // una sosta breve: passare veloce sul bordo (per arrivare a un menu) non apre niente
        let w = DispatchWorkItem { [weak self] in
            self?.attesa = nil
            if let s2 = self?.sulBordo(NSEvent.mouseLocation), s2 == s { self?.apri(su: s) }
        }
        attesa = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22, execute: w)
    }

    /// Lo schermo il cui bordo scelto è sotto il mouse (2 punti di striscia, fuori dalla barra dei menu e dal Dock in basso).
    private func sulBordo(_ p: NSPoint) -> NSScreen? {
        for s in NSScreen.screens {
            let f = s.frame
            guard p.y > f.minY + 60, p.y < f.maxY - 40 else { continue }
            if lato == .sinistra, p.x >= f.minX, p.x <= f.minX + 2 { return s }
            if lato == .destra, p.x <= f.maxX, p.x >= f.maxX - 2 { return s }
        }
        return nil
    }

    // MARK: Le finestre

    func leggi() {
        var out: [VoceBordo] = [], el: [CGWindowID: AXUIElement] = [:]
        let mio = ProcessInfo.processInfo.processIdentifier
        let inFila = Set(Motore.shared.mappa.flatMap { $0.colonne.flatMap { $0.finestre.map(\.id) } })
        // l'ordine di macOS (dalla più in alto alla più in basso), così la finestra appena usata sta in cima
        var ordine: [CGWindowID: Int] = [:]
        if let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] {
            for (i, w) in info.enumerated() { if let n = w[kCGWindowNumber as String] as? CGWindowID { ordine[n] = i } }
        }
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular && app.processIdentifier != mio {
            let axApp = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(axApp, 0.2)
            for w in AX.finestre(axApp) {
                guard AX.stringa(w, kAXSubroleAttribute) == kAXStandardWindowSubrole, let id = AX.id(w) else { continue }
                let nome = app.localizedName ?? app.bundleIdentifier ?? ""
                var t = AX.stringa(w, kAXTitleAttribute) ?? ""
                if t == nome { t = "" }
                out.append(VoceBordo(id: id, app: nome, titolo: t, bundle: app.bundleIdentifier ?? "", pid: app.processIdentifier,
                                     ridotta: AX.vero(w, kAXMinimizedAttribute) || app.isHidden, inFila: inFila.contains(id)))
                el[id] = w
            }
        }
        out.sort { (ordine[$0.id] ?? 10_000, $0.app) < (ordine[$1.id] ?? 10_000, $1.app) }
        voci = Array(out.prefix(14))
        elementi = el
    }

    /// Il clic: la finestra torna dal Dock se ridotta, l'app si mostra, la finestra viene davanti. Se è in fila, Rowline ci scorre.
    func porta(_ v: VoceBordo) {
        chiudi()
        guard let w = elementi[v.id] else { return }
        if v.ridotta { AXUIElementSetAttributeValue(w, kAXMinimizedAttribute as CFString, kCFBooleanFalse) }
        let app = NSRunningApplication(processIdentifier: v.pid)
        if app?.isHidden == true { app?.unhide() }
        if v.inFila { Motore.shared.scegli(v.id) }
        AXUIElementSetAttributeValue(w, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(w, kAXRaiseAction as CFString)
        app?.activate()
    }

    // MARK: Le anteprime (Registrazione schermo, come le anteprime della barra)

    func passa(_ id: CGWindowID?) {
        sopra = id
        guard let id else { foto?.orderOut(nil); return }
        mostraFoto()
        guard CGPreflightScreenCaptureAccess(), anteprime[id] == nil else { return }
        Task {
            guard let c = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false),
                  let w = c.windows.first(where: { $0.windowID == id }) else { return }
            let cfg = SCStreamConfiguration()
            let k = 840 / max(w.frame.width, 1)
            cfg.width = Int(w.frame.width * k); cfg.height = Int(w.frame.height * k); cfg.showsCursor = false
            guard let img = try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: w), configuration: cfg) else { return }
            await MainActor.run { self.anteprime[id] = NSImage(cgImage: img, size: NSSize(width: img.width / 2, height: img.height / 2)) }
        }
    }

    // MARK: I pannelli

    private func pannello(_ v: AnyView) -> PannelloFinestra {
        let p = PannelloFinestra(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false
        p.level = .statusBar
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        p.contentView = NSHostingView(rootView: v)
        return p
    }

    func apri(su s: NSScreen?) {
        guard let s = s ?? NSScreen.main else { return }
        schermo = s
        leggi()
        anteprime = [:]; sopra = nil
        if finestra == nil { finestra = pannello(AnyView(VistaBordo().environmentObject(self).environmentObject(Tinta.shared))) }
        let w: CGFloat = 316, h = voci.isEmpty && !AXIsProcessTrusted() ? 96 : min(CGFloat(max(voci.count, 1)) * 48 + 20, s.visibleFrame.height - 80)
        let x = lato == .sinistra ? s.frame.minX + 12 : s.frame.maxX - 12 - w
        let y = s.visibleFrame.midY - h / 2
        finestra?.setFrame(NSRect(x: x, y: y, width: w, height: h), display: true)
        finestra?.alphaValue = 0
        finestra?.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { c in c.duration = 0.18; finestra?.animator().alphaValue = 1 }
    }

    private func mostraFoto() {
        guard let f = finestra, let s = schermo else { return }
        if foto == nil { foto = pannello(AnyView(VistaAnteprimaBordo().environmentObject(self).environmentObject(Tinta.shared))) }
        let w: CGFloat = 420, h: CGFloat = 290
        let x = lato == .sinistra ? f.frame.maxX + 14 : f.frame.minX - 14 - w
        let y = min(max(NSEvent.mouseLocation.y - h / 2, s.visibleFrame.minY + 10), s.visibleFrame.maxY - h - 10)
        foto?.setFrame(NSRect(x: x, y: y, width: w, height: h), display: true)
        foto?.orderFrontRegardless()
    }

    func chiudi() {
        sopra = nil
        foto?.orderOut(nil)
        finestra?.orderOut(nil)
    }
}

// MARK: - Le viste

struct VistaBordo: View {
    @EnvironmentObject var b: Bordo
    @EnvironmentObject var t: Tinta

    var body: some View {
        VStack(spacing: 4) {
            if b.voci.isEmpty {
                // 29/11: senza Accessibilità la lista resta vuota: si dice perché, non "nessuna finestra"
                if AXIsProcessTrusted() {
                    Text(T("Nessuna finestra aperta", "No open windows")).font(.system(size: 13)).foregroundStyle(t.t2).frame(height: 44)
                } else {
                    Text(T("Per vedere le finestre: Impostazioni di Sistema → Privacy e sicurezza → Accessibilità → Pulsar",
                           "To see your windows: System Settings → Privacy & Security → Accessibility → Pulsar"))
                        .font(.system(size: 12)).foregroundStyle(t.t2).multilineTextAlignment(.center).padding(.horizontal, 16).padding(.vertical, 10)
                }
            }
            ForEach(b.voci) { v in
                Button { b.porta(v) } label: {
                    HStack(spacing: 11) {
                        icona(v).frame(width: 22, height: 22)
                        Text(v.app).font(.system(size: 13.5)).foregroundStyle(t.testo).lineLimit(1).layoutPriority(1)
                        if !v.titolo.isEmpty { Text(v.titolo).font(.system(size: 13.5)).foregroundStyle(t.t2).lineLimit(1) }
                        Spacer(minLength: 6)
                        if v.ridotta { Text(T("ridotta", "min")).font(.system(size: 11.5)).foregroundStyle(t.t3) }
                        else if v.inFila { Text(T("in fila", "in row")).font(.system(size: 11.5)).foregroundStyle(t.t3) }
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 44)
                    .background(Capsule().fill(b.sopra == v.id ? t.sel : .clear))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .onHover { dentro in if dentro { b.passa(v.id) } else if b.sopra == v.id { b.passa(nil) } }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // vetro tinto sulla cornice che galleggia (stile-lori 4b), contenuto pieno
        .background(VisualEffect().clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous)))
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(t.basso.opacity(0.72)))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(t.linea, lineWidth: 1))
        .environment(\.colorScheme, t.schema)
    }

    private func icona(_ v: VoceBordo) -> some View {
        Group {
            if let a = NSRunningApplication(processIdentifier: v.pid), let i = a.icon { Image(nsImage: i).resizable().interpolation(.high) }
            else { RoundedRectangle(cornerRadius: 6).fill(t.sel) }
        }
    }
}

struct VistaAnteprimaBordo: View {
    @EnvironmentObject var b: Bordo
    @EnvironmentObject var t: Tinta

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous).fill(t.basso)
            if let id = b.sopra, let img = b.anteprime[id] {
                Image(nsImage: img).resizable().aspectRatio(contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous)).padding(8)
            } else if !CGPreflightScreenCaptureAccess() {
                Text(T("Anteprime: Impostazioni → Privacy → Registrazione schermo → Pulsar", "Previews: Settings → Privacy → Screen Recording → Pulsar"))
                    .font(.system(size: 12)).foregroundStyle(t.t2).multilineTextAlignment(.center).padding(24)
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(t.linea, lineWidth: 1))
        .environment(\.colorScheme, t.schema)
    }
}

/// Il vetro di sistema dietro il ventaglio.
struct VisualEffect: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView(); v.material = .hudWindow; v.blendingMode = .behindWindow; v.state = .active; return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}
