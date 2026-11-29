// Isola: la Dynamic Island di Pulsar sul notch.
// Spec: docs/2026-10-11-isola-design.md. Logica pura (stati, scelta della fonte) in isola-logica.swift.
// Una fonte dice cosa mostrare; l'isola sceglie chi comanda e si apre, si chiude e segue l'aspetto (Theme).
import SwiftUI
import AppKit

/// Ombra leggera sotto l'isola (l'autore, 11/10 sera): dark matte al 10%, solo perché si sollevi dal fondo.
/// La finestra è più larga e più alta della forma di `shadowPad`, altrimenti l'ombra verrebbe tagliata.
enum IslandMetrics {
    static let shadowPad: CGFloat = 22
    /// Dove sta l'isola visibile sullo schermo (nil quando c'è solo il notch). La legge la lingua dei bordi del trackpad
    /// per mettersi sotto, larga uguale (l'autore, 07/11). Solo dal thread principale.
    static var visibile: NSRect?
    static let shadow = Color(red: 0.115, green: 0.123, blue: 0.160).opacity(0.10)   // il dark matte di Night.rail
    /// 20/11, un cliente con lo Studio Display: "a way to adjust the height of the island, on my Studio Display it's really tiny
    /// and it's up against the album art". Sui monitor senza notch l'isola è alta quanto la barra dei menu (circa 24 pt):
    /// si può alzare. Di serie resta com'era (standard). Sui Mac col notch l'altezza la decide il notch vero e non cambia.
    /// 21/11, l'autore: "per il resize per schermi grandi, dai la possibilità di modificare la grandezza del notch". Una scala sola:
    /// altezza e larghezza crescono insieme (standard 190 pt, grande +20%, molto grande +40%), così le proporzioni restano quelle.
    /// 22/11, l'autore e Mike: si regola l'ALTEZZA, non la misura. Tre scelte e, tenendo premuto ⌥, a mano (2 pt alla volta).
    /// Senza notch alza l'isola chiusa e il margine attorno alla copertina; col notch la chiusa resta del notch vero
    /// e si alza l'isola aperta.
    static let altezze: [(id: String, extra: CGFloat)] = [("standard", 0), ("media", 8), ("alta", 16)]
    static let extraMassimo: CGFloat = 20
    /// Punti in più (0...20): il valore trascinato se c'è, se no quello della scelta.
    static var extra: CGFloat {
        if let v = Impostazioni.doubleSeC(.isolaAltezzaPunti) { return max(0, min(extraMassimo, v)) }
        return altezze.first { $0.id == (Impostazioni.string(.isolaAltezza) ?? "standard") }?.extra ?? 0
    }
    /// La scelta che corrisponde al valore ("" se trascinato a una misura sua).
    static var altezza: String { altezze.first { $0.extra == extra }?.id ?? "" }
    static func imposta(_ e: CGFloat, salva: Bool = true) {
        let v = (max(0, min(extraMassimo, e)) / 2).rounded() * 2
        Impostazioni.set(Double(v), .isolaAltezzaPunti)
        if let id = altezze.first(where: { $0.extra == v })?.id { Impostazioni.set(id, .isolaAltezza) }
        NotificationCenter.default.post(name: cambiata, object: nil)
    }
    /// 22/11 sera, l'autore: "anche in orizzontale e obliquo". Punti di larghezza in più (0...240), a mano dai lati.
    static let larghezzaMassima: CGFloat = 240
    static var extraLarghezza: CGFloat { max(0, min(larghezzaMassima, CGFloat(Impostazioni.doubleSeC(.isolaLarghezzaPunti) ?? 0))) }
    /// Vero se la misura è stata trascinata a mano e non è una delle tre scelte.
    static var personalizzata: Bool { extraLarghezza != 0 || !altezze.contains { $0.extra == extra } }
    static func impostaLarghezza(_ e: CGFloat) {
        Impostazioni.set(Double((max(0, min(larghezzaMassima, e)) / 2).rounded() * 2), .isolaLarghezzaPunti)
        NotificationCenter.default.post(name: cambiata, object: nil)
    }
    /// Una delle tre scelte: altezza sua, larghezza standard.
    static func scegli(_ id: String) {
        Impostazioni.set(0.0, .isolaLarghezzaPunti)
        imposta(altezze.first { $0.id == id }?.extra ?? 0)
    }
    static var haNotch = false
    /// Senza notch: punti in più dell'isola chiusa. Col notch: zero (resta allineata al notch vero).
    static var extraSenzaNotch: CGFloat { haNotch ? 0 : extra }
    /// La larghezza cresce solo di quanto cresce la copertina.
    static var larghezzaSenzaNotch: CGFloat { 190 + extraSenzaNotch + (haNotch ? 0 : extraLarghezza) }
    /// Col notch: punti di larghezza in più dell'isola aperta (mai più stretta del normale, quindi mai del notch).
    static var extraApertaLarghezza: CGFloat { haNotch ? extraLarghezza : 0 }
    /// Col notch: punti in più dell'isola aperta (tre volte quelli scelti, così si vede).
    static var extraAperta: CGFloat { haNotch ? extra * 3 : 0 }
    /// Solo per le prove della build dell'autore (pulsar://isola?senzanotch=1): misura come un monitor senza notch.
    static var provaSenzaNotch = false
    /// 25/11, caso Mike: l'altezza VERA della barra dei menu di quello schermo (frame meno visibleFrame), non il valore fisso
    /// di NSStatusBar.thickness: su monitor grandi con macOS 27 la barra è più alta (lo screenshot di Mike, 82 px a 2x = 41 pt).
    /// Con la barra che si nasconde da sola visibleFrame arriva in cima: si torna al valore di sistema.
    static func altezzaBarra(_ s: NSScreen) -> CGFloat {
        let h = s.frame.maxY - s.visibleFrame.maxY
        return h >= 18 && h <= 60 ? h : NSStatusBar.system.thickness
    }
    /// L'altezza della barra dell'isola chiusa, aggiornata a ogni layout: le viste compatte ne ricavano la loro misura.
    static var barra: CGFloat = 32
    /// La copertina nella forma compatta: il margine sopra e sotto cresce con l'altezza (Mike: "screaming for padding").
    static var margine: CGFloat { 6 + extraSenzaNotch / 4 }
    static var lato: CGFloat { max(14, min(26, barra - 2 * margine)) }
    static let cambiata = Notification.Name("pulsar.isolaAltezza")
}

/// Una fonte dell'isola: musica, avvisi, finestre, widget. Mai lavoro pesante sul filo principale.
protocol IslandSource: AnyObject {
    var id: String { get }
    var priority: Int { get }
    var isActive: Bool { get }
    /// L'isola lo imposta: la fonte lo chiama quando cambia `isActive` o il contenuto compatto.
    var onChange: (() -> Void)? { get set }
    /// Vero per le fonti che vivono nella riga di tessere (musica, video): aprendo l'isola si vede la casa, non una vista sola.
    var usesHome: Bool { get }
    /// Piccola, a sinistra del notch (copertina, icona).
    func compactLeading() -> AnyView
    /// Piccola, a destra del notch (equalizzatore, tempo).
    func compactTrailing() -> AnyView
    func expandedView() -> AnyView
    /// 25/10: quanto spazio serve aperta (larghezza del pannello, altezza sotto la testa). Nil = le misure di prima.
    var panelSize: CGSize? { get }
}

extension IslandSource {
    var panelSize: CGSize? { nil }
}

extension IslandSource { var usesHome: Bool { false } }

/// Fonte di prova: compare solo con lo stato forzato (`pulsar://isola?stato=...`).
private final class ProvaSource: IslandSource {
    let id = "prova"
    let priority = 1
    var isActive = true
    var onChange: (() -> Void)?
    func compactLeading() -> AnyView {
        AnyView(Circle().fill(Theme.accent).frame(width: 16, height: 16))
    }
    func compactTrailing() -> AnyView {
        AnyView(Text("0:42").font(.system(size: 11.5, weight: .medium).monospacedDigit()).foregroundStyle(Color.primary.opacity(0.85)))
    }
    func expandedView() -> AnyView {
        AnyView(
            VStack(alignment: .leading, spacing: 4) {
                Text("Isola").font(.system(size: 17, weight: .regular))
                Text(T("Contenuto di prova", "Test content")).font(.system(size: 12)).foregroundStyle(Color.primary.opacity(0.6))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        )
    }
}

final class IslandModel: ObservableObject {
    @Published var state: IslandState = .rest
    @Published var source: IslandSource?
    @Published var leading: IslandSource?     // chi disegna la metà sinistra della compatta
    @Published var trailing: IslandSource?    // e la destra (Claude, se lavora)
    @Published var isHome = true              // la vista aperta è la casa con le tessere
    @Published var peek: PeekItem?            // la comparsa piccola in corso
    var dial: DialModule?                     // le ghiere di volume e luce, che si aprono dai pulsanti in alto
    var width: CGFloat = 520                  // larghezza dell'isola aperta: decide quante icone di app stanno in alto
    var openGrid: (() -> Void)?               // la griglia delle app (griglia.swift)
    var toggleTheme: (() -> Void)?            // Dark Matte / White Matte per tutto lo schermo (Temi.scegli)
    var home: IslandSource?          // cosa si vede aprendo l'isola quando nessuna fonte è attiva
    let tiles = TileModel()
    var widgets: [IslandWidget] = []
    var notchWidth: CGFloat = 190
    var notchHeight: CGFloat = 32

    // 17/10: trascinare file sul notch. l'autore: "nessuna animazione che captava che stavo trascinando un file,
    // l'immagine si è caricata ma non so dove è andata". Ora l'isola si apre col razzo e dice dove va e quando arriva.
    // 17/10: testa del pannello nuovo (isola-nuova.swift). Cambiare scheda ridisegna subito la finestra:
    // prima restava della misura vecchia per qualche secondo e la Casa copriva le icone in alto.
    /// 24/10: anteprima della Casa a freddo anche mentre Claude lavora (pulsar://isola?freddo=1, freddo=0 la toglie)
    @Published var anteprimaFredda = false { didSet { if anteprimaFredda != oldValue { DispatchQueue.main.async { self.dropChanged?() } } } }
    @Published var tab: IslandTab = .casa { didSet { if tab != oldValue { schedaCambiata?(); DispatchQueue.main.async { self.dropChanged?() } } } }
    /// 13/11: chiamata prima che la forma cambi misura per una scheda nuova (IslandModule tiene la misura di prima).
    var schedaCambiata: (() -> Void)?
    weak var agent: AgentStore?
    @Published var dropHover = false
    /// 22/11: la maniglia dell'altezza (si vede tenendo premuto ⌥ sull'isola) e il trascinamento in corso.
    @Published var maniglia = false
    @Published var trascinando = false
    /// Solo prove (pulsar://isola?maniglia=1): maniglie visibili anche senza ⌥, per provarle col mouse.
    var manigliaFissa = false
    @Published var dropNote: DropNote?
    /// 24/10: l'email aperta nel notch (isola-email.swift); finché c'è il pannello accetta la tastiera
    @Published var email: EmailBozza? { didSet { DispatchQueue.main.async { self.dropChanged?() } } }
    var dropChanged: (() -> Void)?
    /// Vero finché c'è un file in mano: allora "uscito" lo decide la zona fissa del controller, non la finestra che si muove.
    var dragActive: () -> Bool = { false }
    private var dropOff: DispatchWorkItem?
    private var noteOff: DispatchWorkItem?

    /// Dalla finestra (isTargeted): mentre si allarga sotto il file macOS dice "uscito" a ogni passo. Con un file in mano non conta.
    func targetChanged(_ on: Bool) {
        DropLog.add("finestra: file \(on ? "sopra" : "uscito") (drag attivo: \(dragActive()))")
        if !on && dragActive() { return }
        setDropHover(on)
    }

    func setDropHover(_ on: Bool) {
        DropLog.add("zona \(on ? "aperta" : "da chiudere")")
        dropOff?.cancel(); dropOff = nil
        if on {
            if !dropHover { MutaCentro.shared.leggiTrascinamento(); dropHover = true; dropChanged?() }   // 19/10: Muta legge i file in mano
        } else {
            // l'isola cambia misura sotto il file: si chiude solo se il file resta fuori per un attimo
            let w = DispatchWorkItem { [weak self] in self?.dropHover = false; MutaCentro.shared.fineTrascinamento(); self?.dropChanged?() }
            dropOff = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: w)
        }
    }

    func showDrop(_ note: DropNote, for seconds: Double) {
        dropOff?.cancel(); dropHover = false
        noteOff?.cancel()
        dropNote = note
        dropChanged?()
        let w = DispatchWorkItem { [weak self] in self?.dropNote = nil; self?.dropChanged?() }
        noteOff = w
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: w)
    }
}

/// Registro del trascinamento (17/10, per capire dove si perde il file): nella cartella dati (Cartelle.dati), agente/drop.log
enum DropLog {
    private static let url = AgentStore.dir.appendingPathComponent("drop.log")
    private static var last = ""
    static func add(_ s: String) {
        guard s != last else { return }          // niente righe uguali di fila (il mouse si muove spesso)
        last = s
        let line = "\(String(format: "%.2f", Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 1000))) \(s)\n"
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close() }
        else { try? line.data(using: .utf8)!.write(to: url) }
    }
}

/// Cosa dice l'isola dopo un trascinamento: dove è andato il file e se Claude l'ha preso.
struct DropNote: Equatable {
    enum Kind { case toClaude, toTray, taken }
    let kind: Kind
    let names: [String]
}

struct IslandView: View {
    @ObservedObject var model: IslandModel
    @ObservedObject var look = GhieraLook.shared    // cambio aspetto: l'isola si ridisegna subito
    var tap: () -> Void

    private var isolaAperta: Bool { model.state == .expanded || model.state == .alert }
    private var formaIsola: NotchShape { NotchShape(bottom: isolaAperta ? 28 : model.state == .peek ? 14 : 10) }

    var body: some View {
        ZStack(alignment: .top) {
            switch model.state {
            case .rest:
                Color.clear
            case .peek:
                if let p = model.peek {
                    PeekView(item: p, notchHeight: model.notchHeight)
                        .id(p.key + p.title + p.detail)
                        .transition(.opacity.combined(with: .offset(y: -6)))
                }
            case .compact:
                if let l = model.leading, let r = model.trailing {
                    HStack(spacing: 0) {
                        l.compactLeading().frame(maxWidth: .infinity)
                        Spacer().frame(width: model.notchWidth)
                        r.compactTrailing().frame(maxWidth: .infinity)
                    }
                    .padding(.horizontal, 14)      // 25/10, l'autore: "in 4 min" toccava il bordo arrotondato (era 10)
                    .frame(height: model.notchHeight)
                    .transition(.opacity)
                }
            case .expanded, .alert:
                // 17/10: il pannello nuovo sotto la barra dei menu (isola-nuova.swift)
                // 25/10: col tema cambiato a isola aperta le tessere restavano scure (i colori Volta leggono Theme.light,
                // che non è osservato): con l'id sull'aspetto il pannello si ridisegna tutto in Dark o White Matte
                IslandPanelContent(model: model)
                    .id(look.mode)
                    .transition(.scale(scale: 0.97, anchor: .top).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // 09/11, l'autore: riducendo il notch si vedeva un rettangolo velato ad angoli vivi. I due fondi si scambiavano in
        // dissolvenza mentre la finestra si stringeva, e il contenuto che svaniva veniva tagliato dai bordi della finestra.
        // Ora il fondo è una sagoma sola sempre piena, il suo raggio si anima, e il contenuto sta dentro la stessa sagoma.
        // 22/11: la maniglia dell'altezza, dentro il bordo in basso. Senza notch sull'isola chiusa, col notch su quella aperta.
        .overlay(alignment: .bottom) {
            if model.maniglia, IslandMetrics.haNotch ? isolaAperta : !isolaAperta {
                ManigliaIsola(model: model).transition(.opacity)
            }
        }
        .clipShape(formaIsola)
        .background {
            ZStack {
                // compatta e comparsa: nere negli aspetti scuri (continuano il notch vero), chiare in White Matte
                // e negli aspetti chiari (l'autore, 12/10: "il notch deve diventare chiaro in White Matte")
                Group {
                    if Theme.light { Color.clear.modifier(ThemeSurface(mode: look.mode, shape: formaIsola)) }
                    else { formaIsola.fill(Color.black) }
                }
                .shadow(color: isolaAperta ? .clear : Ombra.colore, radius: Ombra.raggio, x: 0, y: Ombra.basso)   // 12/10: l'ombra minima del tema (temi.swift)
                // 17/10: collo nel notch, pannello sotto la barra dei menu; ai lati del collo la barra resta libera
                IslandShellFill(neckWidth: model.notchWidth, neckHeight: model.notchHeight)
                    .opacity(isolaAperta ? 1 : 0)
                // 13/11 sera, l'autore: "i bordi del notch sul convertitore sono angolati e dritti". In Carbone, con Stow
                // aperto, le spalle curve in alto restavano del grigio del fondo, uguale alla barra dei menu, e sparivano
                // (misurato: in Dark Matte c'erano). Negli aspetti scuri la fascia del notch, spalle comprese, è sempre nera.
                if !Theme.light {
                    formaIsola.fill(Color.black)
                        .mask(VStack(spacing: 0) { Rectangle().frame(height: model.notchHeight); Spacer(minLength: 0) })
                        .opacity(isolaAperta ? 1 : 0)
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: tap)
        // 17/10, da coucou: un file trascinato sul notch, anche compatto, diventa contesto per Claude
        .onDrop(of: [.fileURL], isTargeted: Binding(get: { model.dropHover }, set: { model.targetChanged($0) })) { providers in
            IslandDrop.take(providers, model: model)
        }
        .environment(\.colorScheme, Theme.light ? .light : .dark)
        .animation(.spring(response: 0.45, dampingFraction: 0.86), value: model.state)
        .padding(.horizontal, IslandMetrics.shadowPad).padding(.bottom, IslandMetrics.shadowPad)
    }
}

/// Dove vanno i file lasciati sull'isola. Con Claude al lavoro (o toccato da poco) diventano contesto della prossima
/// richiesta: l'hook li aggiunge con UserPromptSubmit. Altrimenti, o tenendo ⌥, vanno nel Vassoio come prima.
enum IslandDrop {
    static weak var store: AgentStore?

    /// Il file andrebbe a Claude adesso? (la vista del trascinamento lo dice prima di lasciarlo)
    static var goesToClaude: Bool { (store?.acceptsContext ?? false) && !NSEvent.modifierFlags.contains(.option) }

    static func take(_ providers: [NSItemProvider], model: IslandModel) -> Bool {
        let toClaude = goesToClaude
        DropLog.add("rilasciato sull'isola: \(providers.count) elementi")
        TrayModel.load(providers) { urls in deliver(urls, toClaude: toClaude, model: model) }
        return true
    }

    static func deliver(_ urls: [URL], toClaude: Bool, model: IslandModel) {
        DropLog.add("letti \(urls.count) file, a \(toClaude ? "Claude" : "Vassoio"): \(urls.map(\.lastPathComponent).joined(separator: ", "))")
        guard !urls.isEmpty else { model.setDropHover(false); return }
        // 19/10: lasciato su una tessera di Muta (scopo, formato, unisci) lo converte Muta; sul posto di prima, come prima
        if MutaCentro.shared.prendi(urls) { DropLog.add("preso da Muta"); model.setDropHover(false); return }
        let names = urls.map(\.lastPathComponent)
        if toClaude, let st = store {
            st.addContext(urls)
            model.showDrop(DropNote(kind: .toClaude, names: names), for: 4)
        } else {
            TrayModel.shared.add(urls)
            model.tiles.layout.add("tray")
            model.showDrop(DropNote(kind: .toTray, names: names), for: 3)
        }
    }
}

enum IslandActions {
    static func settings() { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:")!) }
    static func airDrop() { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app/Contents/Applications/AirDrop.app")) }
    static func files() { NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser) }
    static func notes() {
        if let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Notes") {
            NSWorkspace.shared.openApplication(at: u, configuration: NSWorkspace.OpenConfiguration())
        }
    }
}

/// La finestra dell'isola: come FloatPanel dell'Agente ma sua, così le modifiche a quella (ombre, temi) non la toccano.
final class IslandPanel: NSPanel {
    init(level: NSWindow.Level) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        self.level = level
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovable = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
    }
    /// 24/10: solo mentre c'è l'email da scrivere (come Spotlight: tastiera sì, l'app davanti resta quella)
    var testo = false
    override var canBecomeKey: Bool { testo }
    override var canBecomeMain: Bool { false }
}

/// 17/10: una finestra invisibile grande quanto il notch, sempre lì, che accetta solo file trascinati.
/// Serve perché a isola chiusa la finestra dell'isola non c'è, e durante un trascinamento dal Finder
/// macOS non passa a Pulsar i movimenti del mouse (drop.log vuoto). Sul notch non c'è niente da cliccare.
final class NotchDropCatcher: NSPanel {
    var onEnter: (() -> Void)?
    var onDrop: (([URL]) -> Void)?
    var onMove: (() -> Void)?            // il mouse sopra questa finestra non arriva ai monitor globali: lo si gira all'isola
    init(level: NSWindow.Level) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        self.level = level
        isOpaque = false
        backgroundColor = NSColor(white: 0, alpha: 0.004)    // del tutto trasparente macOS la salterebbe
        hasShadow = false
        isMovable = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        let v = CatchView()
        v.owner = self
        contentView = v
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    private final class CatchView: NSView {
        weak var owner: NotchDropCatcher?
        override init(frame: NSRect) { super.init(frame: frame); registerForDraggedTypes([.fileURL]) }
        required init?(coder: NSCoder) { nil }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach { removeTrackingArea($0) }
            addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self))
        }
        override func mouseEntered(with event: NSEvent) { owner?.onMove?() }
        override func mouseMoved(with event: NSEvent) { owner?.onMove?() }
        override func mouseExited(with event: NSEvent) { owner?.onMove?() }
        override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
            DropLog.add("notch invisibile: file arrivato")
            owner?.onEnter?()
            return .copy
        }
        override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { owner?.onMove?(); return .copy }   // Muta: quale tessera c'è sotto
        override func draggingExited(_ sender: NSDraggingInfo?) { DropLog.add("notch invisibile: file uscito") }
        override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { true }
        override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
            let urls = (sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
            DropLog.add("notch invisibile: rilasciato \(urls.count) file")
            owner?.onDrop?(urls)
            return !urls.isEmpty
        }
    }
}

final class IslandModule {
    let model = IslandModel()
    var dialStore: DialStore?                    // il timer dei widget è quello della Ghiera
    var agentStore: AgentStore?                  // Claude Code nel notch
    private var agentSource: AgentIslandSource?
    private var animaSource: AnimaSource?            // 12/10: dettatura, comandi, cerchia e chiedi (anima.swift)
    private let watch = SystemWatch()
    private var tilesWatch: Any?
    private var win: IslandPanel?
    private var catcher: NotchDropCatcher?
    private var catcherRaised = false
    private let islandLevel = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
    private var sources: [IslandSource] = []
    private let prova = ProvaSource()
    private let media = MediaSource()
    private let browser = BrowserMediaSource()
    private let promemoria = PromemoriaSource()     // 31/10: i promemoria delle attività (isola-promemoria.swift)
    private let promesse = PromesseSource()         // 01/11: le promesse di WhatsApp e Mail (Moduli/Promesse)
    private let riunione = RiunioneSource()         // fase 4: la prossima riunione (riunione-isola.swift)
    private var dwellWork: DispatchWorkItem?
    private var forced: IslandState?
    private var hover = false
    private var pinnedOpen = false
    private var hoverWork: DispatchWorkItem?
    private var opzioneTimer: Timer?
    /// Solo col mouse sull'isola: ⌥ premuto o lasciato senza muovere il mouse mostra o nasconde le maniglie.
    private func guardaOpzione() {
        guard opzioneTimer == nil else { return }
        opzioneTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in self?.mouseMoved() }
    }
    private var monitors: [Any] = []
    private var shown = false
    /// 13/11, l'autore: "quando apro il terzo menu e torno su Home si chiude, perché la Home è più stretta e il mouse resta
    /// fuori". Al cambio di scheda si tiene la sagoma di prima: finché il mouse resta lì dentro, l'isola resta aperta.
    private var sagomaTenuta: NSRect?

    var enabled: Bool {
        get { Impostazioni.object(.isolaEnabled) as? Bool ?? true }
        set { Impostazioni.set(newValue, .isolaEnabled); RegistroModuli.shared.riapplica() }
    }

    func register(_ s: IslandSource) {
        s.onChange = { [weak self] in self?.layout(animated: true) }
        sources.append(s)
        layout(animated: true)
    }

    /// Reel: mouse "sopra" l'isola senza il mouse vero (il puntatore del video è finto).
    /// Durante il reel il mouse vero non conta (se lo tocchi non apre e non chiude l'isola).
    var demoLock = false
    func demoHover(_ on: Bool) { hover = on; if !on { pinnedOpen = false }; layout(animated: true) }
    var demoMedia: MediaSource { media }

    /// Per le prove: `nil` torna al comportamento normale.
    func force(_ s: IslandState?) {
        forced = s
        if !enabled { enabled = true }
        layout(animated: true)
    }

    // MARK: schermo e notch (stessa lettura di AgentModule.notchSize)

    private var screen: NSScreen {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main ?? NSScreen.screens[0]
    }
    private var notchSize: CGSize {
        let s = screen
        guard !IslandMetrics.provaSenzaNotch, s.safeAreaInsets.top > 0, let l = s.auxiliaryTopLeftArea, let r = s.auxiliaryTopRightArea else {
            IslandMetrics.haNotch = false
            // Mac senza notch: 190 pt in alto al centro, alta quanto la barra dei menu più quanto scelto in Impostazioni → Isola
            return CGSize(width: IslandMetrics.larghezzaSenzaNotch, height: IslandMetrics.altezzaBarra(s) + IslandMetrics.extraSenzaNotch)
        }
        IslandMetrics.haNotch = true
        return CGSize(width: s.frame.width - l.width - r.width, height: s.safeAreaInsets.top)
    }

    // MARK: vita

    private func start() {
        guard win == nil else { return }
        let lvl = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        let w = IslandPanel(level: lvl)
        w.contentView = FirstClickHost(rootView: IslandView(model: model, tap: { [weak self] in self?.togglePinned() }))
        win = w
        let c = NotchDropCatcher(level: lvl)
        c.onEnter = { [weak self] in self?.model.setDropHover(true) }
        c.onDrop = { [weak self] urls in
            guard let self else { return }
            IslandDrop.deliver(urls, toClaude: IslandDrop.goesToClaude, model: self.model)
        }
        c.onMove = { [weak self] in self?.mouseMoved() }
        catcher = c
        placeCatcher()
        DropLog.add("avvio: schermo \(Int(screen.frame.width))x\(Int(screen.frame.height)), notch \(notchSize), finestra invisibile \(c.frame)")
        model.home = media
        model.widgets = [MusicWidget(media: media), WeatherWidget(), CalendarWidget(), TimerWidget(dial: dialStore),
                         YouTubeWidget(browser: browser), WindowWidget(), MessagesWidget(), ClipboardWidget(), TrayWidget(),
                         RecentsWidget(), MacWidget(), TodoWidget(), PromesseWidget(),
                         ControlsWidget(model: model), PowerWidget(), StatsWidget()]
        model.widgets += [ClockWidget(), MonthWidget(), SunWidget()]   // 14/10: da LaunchMe, forme Braun (widget-braun.swift)
        model.widgets.append(LanciatoriWidget()) // 24/10: i Lanciatori, nella Lite dal 24/10 sera (Moduli/Lanciatori)
        // 12/10 sera: una volta sola, le tessere nuove che contano di più entrano nella riga (le altre dai chip)
        // 12/10 tarda sera, l'autore: "meteo non ha senso così largo", "Spotify riempi la sezione": meteo 2 celle, musica 3
        if !Impostazioni.bool(.isolaMeteoStretto) {
            Impostazioni.set(true, .isolaMeteoStretto)
            model.tiles.layout.resize("weather", to: 2); model.tiles.layout.resize("music", to: 3)
        }
        if !Impostazioni.bool(.isolaBraun1) {           // 14/10: orologio e mese entrano nella riga una volta
            Impostazioni.set(true, .isolaBraun1)
            model.tiles.layout.add("month", cells: 1)     // 15/11: l'orologio non entra più di serie
        }
        if !Impostazioni.bool(.isolaOrologioVia1) {       // 15/11, l'autore: "dell'orologio non se ne fa nulla". Una volta sola:
            Impostazioni.set(true, .isolaOrologioVia1)     // chi lo riaccende da Impostazioni → Isola se lo tiene
            model.tiles.layout.remove("clock")
        }
        if !Impostazioni.bool(.isolaPrioritaLarga) {      // la priorità respira su tre celle
            Impostazioni.set(true, .isolaPrioritaLarga)
            model.tiles.layout.resize("todo", to: 3)
        }
        if !Impostazioni.bool(.isolaHitodama1) {
            Impostazioni.set(true, .isolaHitodama1)
            model.tiles.layout.add("controls"); model.tiles.layout.add("todo")
        }
        if !Impostazioni.bool(.isolaLanciatori1) {     // 24/10: i Lanciatori entrano nella riga una volta, su due celle
            Impostazioni.set(true, .isolaLanciatori1)
            model.tiles.layout.add("lanciatori", cells: 2)
        }
        ClipboardHistory.shared.start()
        RecentApps.shared.start()
        // 12/10 notte: WhatsApp si legge dall'avvio se la tessera è nella riga, così non mostra "chiuso" per i primi secondi
        if model.tiles.layout.tiles.contains(where: { $0.id == "messages" }) { WhatsAppReader.shared.retain() }
        tilesWatch = model.tiles.objectWillChange.sink { [weak self] in DispatchQueue.main.async { self?.layout(animated: true) } }
        media.onChange = { [weak self] in self?.layout(animated: true) }
        sources.append(media)
        media.start()
        EdgeGlow.shared.start(media: media)          // 14/10: il bordo dello schermo a ritmo (si accende dal menu)
        browser.onChange = { [weak self] in self?.layout(animated: true) }
        sources.append(browser)
        browser.start()
        if model.dropChanged == nil { model.dropChanged = { [weak self] in self?.layout(animated: true) } }
        NotchMinimal.shared.model = model       // 13/11: il cambio Completo / Minimal ridisegna subito
        model.schedaCambiata = { [weak self] in
            guard let self, let f = self.win?.frame else { return }
            self.sagomaTenuta = self.sagomaTenuta.map { $0.union(f) } ?? f
        }
        if let st = agentStore {
            IslandDrop.store = st
            model.agent = st
            st.onContextTaken = { [weak self] names in self?.model.showDrop(DropNote(kind: .taken, names: names), for: 3) }
            model.dropChanged = { [weak self] in self?.layout(animated: true) }
            model.dragActive = { [weak self] in self?.draggingFile ?? false }
            let a = AgentIslandSource(store: st)
            a.onChange = { [weak self] in self?.layout(animated: true) }
            agentSource = a
            sources.append(a)
        }
        let amb = AmbientSource()                        // 12/10 sera: il LED resta anche quando non c'è altro (nothing.swift)
        amb.onChange = { [weak self] in self?.layout(animated: true) }
        sources.append(amb)
        let an = AnimaSource(anima: .shared)
        an.onChange = { [weak self] in self?.layout(animated: true) }
        animaSource = an
        sources.append(an)
        riunione.onChange = { [weak self] in self?.layout(animated: true) }
        riunione.chiudi = { [weak self] in self?.chiudi() }      // Entra e Apri nel Calendario chiudono l'isola
        sources.append(riunione)
        riunione.start()
        promemoria.onChange = { [weak self] in self?.layout(animated: true) }     // 31/10: isola-promemoria.swift
        promemoria.chiudi = { [weak self] in self?.chiudi() }
        sources.append(promemoria)
        promemoria.start()
        promesse.onChange = { [weak self] in self?.layout(animated: true) }
        promesse.chiudi = { [weak self] in self?.chiudi() }
        sources.append(promesse)
        promesse.start()
        let move: (NSEvent) -> Void = { [weak self] _ in self?.mouseMoved() }
        if let g = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: move) { monitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved, handler: { move($0); return $0 }) { monitors.append(l) }
        // un clic fuori chiude l'isola aperta con un clic
        let fuori: (NSEvent) -> Void = { [weak self] _ in
            self?.dragBase = NSPasteboard(name: .drag).changeCount     // 17/10: per riconoscere un file trascinato dopo
            DispatchQueue.main.async { self?.clickOutside() }
        }
        if let g = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp, handler: { [weak self] _ in
            DispatchQueue.main.async { if self?.model.dropHover == true { self?.model.setDropHover(false) } }
        }) { monitors.append(g) }
        if let g = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: fuori) { monitors.append(g) }
        PeekCenter.shared.onChange = { [weak self] in self?.layout(animated: true) }
        watch.start()
        NotificationCenter.default.addObserver(forName: IslandMetrics.cambiata, object: nil, queue: .main) { [weak self] _ in
            self?.layout(animated: false)
            self?.placeCatcher()
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.layout(animated: false)
            self?.placeCatcher()
        }
        layout(animated: false)
    }

    /// La finestra che accetta i file: esattamente sul notch, sotto l'isola (che quando si apre le sta sopra).
    /// In modalità rilascio si allarga quanto tutta la zona e sale sopra l'isola: il rilascio lo prende lei (AppKit),
    /// perché quello di SwiftUI sull'isola che si anima si perdeva (drop.log del 17/10: "file uscito" e nessun rilascio).
    private func placeCatcher() {
        guard let c = catcher else { return }
        let sf = screen.frame, n = notchSize
        let raise = model.dropHover
        if raise {
            c.level = NSWindow.Level(rawValue: islandLevel.rawValue + 1)
            c.setFrame(dropZone, display: false)
            c.orderFrontRegardless()
        } else {
            c.level = islandLevel
            c.setFrame(NSRect(x: sf.midX - n.width / 2, y: sf.maxY - n.height, width: n.width, height: n.height), display: false)
            c.orderFrontRegardless()
            win.map { if $0.isVisible { $0.orderFrontRegardless() } }
        }
        if raise != catcherRaised { DropLog.add("notch invisibile: \(raise ? "allargato su tutta la zona" : "tornato sul notch")") }
        catcherRaised = raise
    }

    private func stop() {
        catcher?.orderOut(nil); catcher = nil
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors = []
        media.stop()
        browser.stop()
        riunione.stop()
        promemoria.stop()
        promesse.stop()
        Promesse.shared.stop()
        watch.stop()
        PeekCenter.shared.onChange = nil
        ClipboardHistory.shared.stop()
        RecentApps.shared.stop()
        tilesWatch = nil
        sources.removeAll { $0 === media || $0 === browser || $0 === agentSource || $0 === animaSource || $0 === riunione || $0 === promemoria || $0 === promesse || $0 is AmbientSource }
        agentSource = nil
        animaSource = nil
        NotificationCenter.default.removeObserver(self)
        win?.orderOut(nil)
        win = nil
        shown = false
    }

    // MARK: mouse

    /// La forma dell'isola dentro la finestra: tolto il margine dell'ombra.
    private func contentFrame(_ f: NSRect) -> NSRect {
        let p = IslandMetrics.shadowPad
        return NSRect(x: f.minX + p, y: f.minY + p, width: f.width - 2 * p, height: f.height - p)
    }

    /// La fascia sensibile: il notch e un po' di margine, fino al bordo alto dello schermo.
    private var wakeZone: NSRect {
        let sf = screen.frame, n = notchSize
        let w = n.width + 60
        return NSRect(x: sf.midX - w / 2, y: sf.maxY - n.height - 2, width: w, height: n.height + 6)
    }

    /// Il mouse in alto sul notch apre l'isola dopo un secondo; uscendo si chiude dopo mezzo secondo.
    /// Un file trascinato da un'altra app: tasto premuto e appunti del trascinamento cambiati dall'ultimo clic.
    private var dragBase = NSPasteboard(name: .drag).changeCount
    /// La zona di rilascio aperta, con un margine: la stessa misura che le dà layout (520 x notch + 104).
    private var dropZone: NSRect {
        let sf = screen.frame, n = notchSize
        return NSRect(x: sf.midX - 300, y: sf.maxY - n.height - 180, width: 600, height: n.height + 180)   // 19/10: alta quanto le tessere di Muta
    }
    private var draggingFile: Bool {
        guard NSEvent.pressedMouseButtons & 1 != 0 else { return false }
        let pb = NSPasteboard(name: .drag)
        return pb.changeCount != dragBase && (pb.types ?? []).contains(.fileURL)
    }

    private func mouseMoved() {
        guard win != nil, !demoLock else { return }
        let p = NSEvent.mouseLocation
        if NSEvent.pressedMouseButtons & 1 != 0, p.y > screen.frame.maxY - 90 {
            DropLog.add("trascino in alto: x \(Int(p.x)) y \(Int(p.y)), notch \(Int(wakeZone.minX))-\(Int(wakeZone.maxX)) da y \(Int(wakeZone.minY)), file \(draggingFile)")
        }
        // 17/10: un file portato vicino al notch apre subito la zona di rilascio, anche a isola chiusa
        if NSEvent.pressedMouseButtons & 1 != 0, wakeZone.insetBy(dx: -40, dy: -10).contains(p) {
            let pb = NSPasteboard(name: .drag)
            DropLog.add("mouse premuto sul notch: drag cambiato \(pb.changeCount != dragBase), tipi \((pb.types ?? []).map(\.rawValue).prefix(3).joined(separator: " "))")
        }
        if draggingFile {
            // per aprirla basta il notch; una volta aperta conta tutta la zona di rilascio (fissa, non la finestra che si anima)
            if wakeZone.insetBy(dx: -40, dy: -10).contains(p) || (model.dropHover && dropZone.contains(p)) {
                model.setDropHover(true)
                mutaPunto(p)
                return
            }
            if model.dropHover { model.setDropHover(false) }
        }
        var inside = wakeZone.contains(p)
        if shown, let f = win?.frame, contentFrame(f).insetBy(dx: -6, dy: -6).contains(p) { inside = true; sagomaTenuta = nil }
        if !inside, let t = sagomaTenuta {
            if shown, contentFrame(t).insetBy(dx: -6, dy: -6).contains(p) { inside = true } else { sagomaTenuta = nil }
        }
        // 22/11: con ⌥ sull'isola compare la maniglia dell'altezza. Senza notch l'isola resta chiusa (la maniglia è sua);
        // col notch si apre come sempre e la maniglia sta sull'isola aperta. Mentre si trascina non sparisce.
        let opzione = NSEvent.modifierFlags.contains(.option)
        let vuole = (inside && opzione) || model.manigliaFissa || model.trascinando
        if model.maniglia != vuole { withAnimation(.easeOut(duration: 0.15)) { model.maniglia = vuole } }
        // 22/11 sera, l'autore: "si vedano solo premendo il tasto". Premere o lasciare ⌥ senza muovere il mouse non
        // manda movimenti: finché il mouse è sull'isola si guarda il tasto 10 volte al secondo (niente permessi in più).
        if inside || model.trascinando { guardaOpzione() } else { opzioneTimer?.invalidate(); opzioneTimer = nil }
        if inside, opzione || model.manigliaFissa, !IslandMetrics.haNotch {
            dwellWork?.cancel(); dwellWork = nil
            return
        }
        if model.trascinando { return }
        if inside {
            hoverWork?.cancel(); hoverWork = nil
            if !hover && dwellWork == nil {
                let w = DispatchWorkItem { [weak self] in self?.dwellWork = nil; self?.hover = true; self?.layout(animated: true) }
                dwellWork = w
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: w)
            }
        } else {
            dwellWork?.cancel(); dwellWork = nil
            if hover && hoverWork == nil {
                let w = DispatchWorkItem { [weak self] in self?.hover = false; self?.hoverWork = nil; self?.layout(animated: true) }
                hoverWork = w
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: w)
            }
        }
    }

    /// Muta: il mouse in coordinate delle tessere (il contenuto parte 20 pt dentro il pannello largo 600, sotto il notch + 8).
    private func mutaPunto(_ p: NSPoint) {
        let sf = screen.frame, n = notchSize
        MutaCentro.shared.puntatore(CGPoint(x: p.x - (sf.midX - 300 + 20), y: (sf.maxY - n.height - 8) - p.y))
    }

    private func togglePinned() {
        pinnedOpen.toggle()
        layout(animated: true)
    }

    /// Chiude l'isola aperta, anche se era fissata col clic (fase 4: dopo Entra o Apri nel Calendario).
    private func chiudi() {
        pinnedOpen = false
        hover = false
        dwellWork?.cancel(); dwellWork = nil
        hoverWork?.cancel(); hoverWork = nil
        model.tiles.editing = false
        layout(animated: true)
    }

    private func clickOutside() {
        // 01/11: una domanda o un permesso di Claude aperti da soli si mettono da parte con un clic fuori (isola-agente.swift)
        if agentSource?.alert == true, agentSource?.pending == true, let f = win?.frame, !contentFrame(f).contains(NSEvent.mouseLocation) {
            agentSource?.mettiDaParte()
            hover = false
        }
        // 01/11: anche lo stato forzato dalle prove (pulsar://isola?stato=) cede a un clic vero fuori: prima l'isola restava aperta
        guard pinnedOpen || model.tiles.editing || forced != nil, let f = win?.frame, !contentFrame(f).contains(NSEvent.mouseLocation) else {
            layout(animated: true); return
        }
        forced = nil
        pinnedOpen = false
        model.tiles.editing = false
        layout(animated: true)
    }

    // MARK: layout

    private var current: IslandSource? {
        let all = forced != nil ? sources + [prova] : sources
        let offers = all.map { SourceOffer(id: $0.id, priority: $0.priority, active: $0.isActive) }
        guard let id = IslandLogic.pick(offers, pinned: nil) else { return nil }
        return all.first { $0.id == id }
    }

    /// La misura verso cui l'ultima animazione sta andando (durante l'animazione win.frame è ancora quella vecchia).
    private var meta: NSRect = .zero

    private func layout(animated: Bool) {
        guard let win else { return }
        let src = current
        let alert = agentSource?.alert == true || animaSource?.alert == true
        let peekItem = PeekCenter.shared.current
        let scrive = model.email != nil
        let dropping = model.dropHover || model.dropNote != nil || scrive
        // 31/10: nella scheda Oggi si scrive (attività e nota): la finestra accetta la tastiera solo quando si clicca un campo
        win.testo = scrive || model.tab == .oggi
        if scrive && !win.isKeyWindow { DispatchQueue.main.async { win.makeKey() } }
        if model.dropHover != catcherRaised { placeCatcher() }
        let state = dropping ? .alert : forced ?? IslandLogic.state(hover: hover, pinnedOpen: pinnedOpen || model.tiles.editing, alert: alert,
                                                hasContent: src != nil || hover || pinnedOpen || model.tiles.editing, peek: peekItem != nil)
        // 18/11 consumo: ogni @Published riassegnato, anche uguale, ridisegna tutta l'isola. Si scrive solo se cambia.
        if model.peek != peekItem { model.peek = peekItem }
        if agentSource?.recentlyDone == true {      // a fine lavoro l'avviso si ritira da solo dopo sei secondi
            DispatchQueue.main.asyncAfter(deadline: .now() + 6.3) { [weak self] in self?.layout(animated: true) }
        }
        // compatta in due metà: Claude a destra del notch se lavora, a sinistra la musica (o il tempo)
        // fase 4: solo se la fonte scelta non conta più di Claude (la riunione, 80, batte Claude che lavora o ha finito)
        if let a = agentSource, animaSource?.isActive != true,
           IslandLogic.claudeAiLati(agente: SourceOffer(id: a.id, priority: a.priority, active: a.isActive),
                                    scelta: src.map { SourceOffer(id: $0.id, priority: $0.priority, active: $0.isActive) }) {
            if model.leading !== a { model.leading = a }          // 17/10: il razzo a sinistra, le sessioni a destra (anteprima approvata)
            if model.trailing !== a { model.trailing = a }
        } else {
            if model.leading !== src { model.leading = src }
            if model.trailing !== src { model.trailing = src }
        }
        let casa = src.map { $0.usesHome } ?? true
        if model.isHome != casa { model.isHome = casa }
        let notch = notchSize
        IslandMetrics.barra = notch.height
        // 20/11: notchWidth e notchHeight non sono osservati: se cambiano (altezza scelta, monitor diverso) si ridisegna a mano
        if model.notchHeight != notch.height || model.notchWidth != notch.width { model.objectWillChange.send() }
        model.notchWidth = notch.width
        model.notchHeight = notch.height
        if model.source !== src { model.source = src }
        if model.state != state { model.state = state }

        let sf = screen.frame
        let wing: CGFloat = 46
        let schedaLarga = model.tab == .oggi
        var w: CGFloat, h: CGFloat
        switch state {
        case .rest:     w = notch.width + 20;                h = notch.height
        case .compact:  w = notch.width + 2 * wing + 20;     h = notch.height
        case .peek:     w = peekItem.map { PeekView.width($0, notch: notch.width) } ?? notch.width + 20; h = notch.height + (peekItem?.kind == "cuffie" ? CuffiePeek.altezza + 4 : (IslandMetrics.haNotch ? 28 : max(0, 26 - notch.height)))   // 25/11: senza notch niente fascia vuota
        case .expanded, .alert:
            // 17/10 sera: pannello attaccato al bordo alto, testa nella fascia del notch: notch + 8 + tessera + 10
            if scrive { w = 600; h = notch.height + 8 + EmailCard.altezza + 10 }
            else if dropping { w = 600; h = notch.height + 8 + (MutaCentro.shared.mostraTessere && model.dropNote == nil ? MutaZona.altezza : 132) + 10 }
            else if let s = src, !s.usesHome {
                if let a = s as? AgentIslandSource { w = 680; h = notch.height + 8 + a.height + 10 }
                else if let ps = s.panelSize { w = ps.width; h = notch.height + 8 + ps.height + 10 }   // 25/10: misurata sul contenuto
                else { w = 600; h = notch.height + 8 + 150 }
            } else if schedaLarga {
                w = min(OggiMetrics.larghezza, sf.width - 40); h = notch.height + 8 + OggiMetrics.altezza + 10
            } else if model.tab == .tessere {
                // più bassa della Casa (l'autore, 17/10); il cambio di scheda ridisegna subito, quindi niente più icone coperte
                w = min(max(700, model.tiles.layout.width(cell: TileMetrics.cell, gap: TileMetrics.gap) + 40), sf.width - 40)
                h = notch.height + 8 + TileMetrics.rowH + 10 + (model.tiles.editing ? 32 : 0)
            } else {
                // 24/10: a freddo (né Claude né musica che suona) un riquadro solo, un pelo più stretto
                let freddo = model.anteprimaFredda || ((agentSource?.isActive != true) && ((model.home as? MediaSource)?.track?.playing != true))
                w = freddo ? 580 : 620; h = notch.height + 8 + 128 + 10   // 31/10: senza il secondo riquadro, un pelo più larga del freddo
            }
        }
        // 22/11: col notch l'altezza scelta alza l'isola aperta (non email e trascinamento, che hanno misure loro)
        if state == .expanded || state == .alert, !scrive, !dropping {
            h += IslandMetrics.extraAperta
            w = min(w + IslandMetrics.extraApertaLarghezza, sf.width - 40)
        }
        model.width = w
        // il corpo, senza le due spalle da 10 punti in alto (NotchShape): i fianchi della lingua stanno in colonna con questi
        IslandMetrics.visibile = state != .rest ? NSRect(x: sf.midX - w / 2 + 10, y: sf.maxY - h, width: w - 20, height: h) : nil
        let pad = IslandMetrics.shadowPad
        let frame = NSRect(x: sf.midX - w / 2 - pad, y: sf.maxY - h - pad, width: w + 2 * pad, height: h + pad)
        let show = state != .rest
        if show && !shown {
            // parte dalla forma del notch e si apre da lì
            win.setFrame(NSRect(x: sf.midX - (notch.width + 20) / 2 - pad, y: sf.maxY - notch.height - pad, width: notch.width + 20 + 2 * pad, height: notch.height + pad), display: false)
            win.orderFrontRegardless()
        }
        shown = show
        // 18/11 consumo: la stessa misura non si rianima. Prima ogni layout(animated:) faceva 0,55 s di animazione della
        // finestra anche a misura uguale, e per tutto quel tempo l'isola si ridisponeva a ogni fotogramma.
        if animated && win.frame == frame && meta == frame && show { return }
        meta = frame
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = model.tiles.editing ? 0.15 : 0.55
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1)
                win.animator().setFrame(frame, display: true)
            } completionHandler: { [weak self] in
                if self?.shown == false { win.orderOut(nil) }
            }
        } else {
            win.setFrame(frame, display: true)
            if !show { win.orderOut(nil) }
        }
    }
}

// 25/11: la luce che reagisce (Moduli/Luce) prende il posto dell'isola mentre è accesa: una sola isola, mai due sovrapposte.
extension IslandModule {
    func velaPerLuce(_ nascosta: Bool) {
        guard let w = win else { return }
        NSAnimationContext.runAnimationGroup { c in c.duration = nascosta ? 0.18 : 0.3; w.animator().alphaValue = nascosta ? 0 : 1 }
    }
}

// MARK: - Registro dei moduli (fase 2): l'Isola vale solo con Pulsar Complete

extension IslandModule: ModuloPulsar {
    var id: String { "isola" }
    var nome: String { T("Isola nel notch", "Notch island") }
    var prodotto: Prodotto { .complete }
    var permessi: [Permesso] { [.accessibilita, .automazione, .registrazioneSchermo, .calendario, .fullImmersione, .bluetooth] }
    var acceso: Bool { enabled }
    func avvia() { start() }                        // start() esce subito se è già partita
    func ferma() { if win != nil { stop() } }
    /// Dalla pagina Isola: l'interruttore della riunione è cambiato.
    func riunioneCambiata() { riunione.rivaluta() }
}


/// 22/11 sera: le maniglie dell'isola, come i bordi di una finestra del Finder. Il bordo in basso cambia l'altezza,
/// i lati la larghezza (insieme, perché l'isola sta al centro), gli angoli in basso tutte e due. L'isola cambia sotto il
/// dito mentre si trascina: la misura si legge dalla posizione vera del mouse sullo schermo, non dal gesto, così non
/// salta quando la finestra cambia misura. Doppio clic su una maniglia: torna Standard.
struct ManigliaIsola: View {
    @ObservedObject var model: IslandModel
    enum Verso { case basso, sinistra, destra, angoloSx, angoloDx }
    @State private var attiva: Verso?
    @State private var inizio: (p: NSPoint, h: CGFloat, w: CGFloat)?
    @State private var sopra: Verso?

    var body: some View {
        ZStack {
            presa(.basso, w: 30, h: 4).frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, IslandMetrics.haNotch ? 5 : 2)
            // sull'isola chiusa (bassa) i lati si trascinano ma la lineetta non si vede: si sovrapporrebbe agli angoli
            HStack {
                presa(.sinistra, w: 4, h: 14, visibile: IslandMetrics.haNotch)
                Spacer(minLength: 0)
                presa(.destra, w: 4, h: 14, visibile: IslandMetrics.haNotch)
            }.padding(.horizontal, 4).padding(.top, IslandMetrics.haNotch ? model.notchHeight : 0)
            HStack {
                presa(.angoloSx, w: 7, h: 7)
                Spacer(minLength: 0)
                presa(.angoloDx, w: 7, h: 7)
            }.frame(maxHeight: .infinity, alignment: .bottom).padding(.horizontal, IslandMetrics.haNotch ? 16 : 6).padding(.bottom, IslandMetrics.haNotch ? 8 : 3)
        }
    }

    private func cursore(_ v: Verso) -> NSCursor {
        switch v {
        case .basso: return .frameResize(position: .bottom, directions: .all)
        case .sinistra: return .frameResize(position: .left, directions: .all)
        case .destra: return .frameResize(position: .right, directions: .all)
        case .angoloSx: return .frameResize(position: .bottomLeft, directions: .all)
        case .angoloDx: return .frameResize(position: .bottomRight, directions: .all)
        }
    }

    private func presa(_ v: Verso, w: CGFloat, h: CGFloat, visibile: Bool = true) -> some View {
        let accesa = attiva == v || (attiva == nil && sopra == v)
        let forma = (v == .angoloSx || v == .angoloDx) ? AnyShape(Circle()) : AnyShape(Capsule())
        return forma.fill(Color.white.opacity(!visibile && !accesa ? 0 : accesa ? 1 : 0.55))
            .frame(width: attiva == v ? w * (h > w ? 1.4 : 1.25) : w, height: attiva == v ? h * (h > w ? 1.25 : 1.4) : h)
            .shadow(color: .white.opacity(attiva == v ? 0.45 : 0), radius: 4)
            .padding(8).contentShape(Rectangle())
            .animation(.easeOut(duration: 0.15), value: accesa)
            .onHover { dentro in
                sopra = dentro ? v : (sopra == v ? nil : sopra)
                if dentro { cursore(v).push() } else if attiva == nil { NSCursor.pop() }
            }
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in trascina(v) }
                .onEnded { _ in
                    attiva = nil; inizio = nil; model.trascinando = false
                    if sopra != v { NSCursor.pop() }
                })
            .simultaneousGesture(TapGesture(count: 2).onEnded { IslandMetrics.scegli("standard") })
            .help(T("Trascina per cambiare la misura, doppio clic per Standard", "Drag to resize, double-click for Standard"))
    }

    private func trascina(_ v: Verso) {
        let p = NSEvent.mouseLocation          // punti dello schermo: y verso l'alto
        if inizio == nil {
            inizio = (p, IslandMetrics.extra, IslandMetrics.extraLarghezza)
            attiva = v; model.trascinando = true
            cursore(v).set()
        }
        guard let i = inizio else { return }
        Self.applica(v, da: i, a: p)
        cursore(v).set()
    }

    /// Il conto del trascinamento, uguale per il mouse vero e per la prova (pulsar://isola?provamaniglia=).
    static func applica(_ v: Verso, da i: (p: NSPoint, h: CGFloat, w: CGFloat), a p: NSPoint) {
        let giu = i.p.y - p.y                  // in giù = più alta
        let k: CGFloat = IslandMetrics.haNotch ? 3 : 1    // col notch l'isola aperta cresce di 3 pt per punto
        let fuori: CGFloat = v == .sinistra || v == .angoloSx ? i.p.x - p.x : p.x - i.p.x
        if v != .sinistra && v != .destra { IslandMetrics.imposta(i.h + giu / k) }
        if v != .basso { IslandMetrics.impostaLarghezza(i.w + 2 * fuori) }   // il bordo segue il dito: l'isola cresce dai due lati
    }

    /// Prova (solo build dell'autore): muove un punto finto di (dx, dy) in 40 passi da 16 ms, come un dito che trascina.
    static func prova(_ v: Verso, dx: CGFloat, dy: CGFloat) {
        let i = (p: NSPoint(x: 0, y: 0), h: IslandMetrics.extra, w: IslandMetrics.extraLarghezza)
        for n in 1...40 {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(n) * 0.016) {
                let t = CGFloat(n) / 40
                applica(v, da: i, a: NSPoint(x: dx * t, y: -dy * t))
            }
        }
    }
}
