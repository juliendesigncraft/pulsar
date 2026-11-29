// Luce che reagisce (24/11/2026, per tutti dal 29/11). Quando succede qualcosa il notch si allarga in una banda nera stretta
// e una luce corre dal notch lungo il bordo alto dello schermo fino agli angoli, poi rientra. Tre strati (alone, linea, cuore
// chiaro) coi colori dei temi: blu per volume, luce e screenshot, bianco per le scorciatoie, arancio quando Claude aspetta o il
// timer è finito, verde quando Claude ha finito, rosso per i test falliti, viola tenue per la riunione che inizia.
// Spenta di serie (regola di Pulsar: funzioni facoltative): Impostazioni, pagina Isola, gruppo Luce.
// Eventi: volume dal cambio vero (CoreAudio), luce dello schermo dai tasti (NSEvent .systemDefined), copia dagli appunti,
// ⌘V ⌘Z ⌘S dal monitor dei tasti (serve Accessibilità, lo stesso permesso dei suoni dei tasti), screenshot da Spotlight,
// stato di Claude Code dall'AgentStore, timer della Ghiera, riunione che entra nei suoi 5 minuti.
// Prova senza tasti (solo build dell'autore): pulsar://luce?evento=volume|scorciatoia|lavora|attesa|fatto|errore|screenshot|riunione|timer|spegni
import SwiftUI
import AppKit
import Combine
import CoreAudio
import AudioToolbox

final class LuceReagisce: ObservableObject {
    static let shared = LuceReagisce()

    enum Evento: String, CaseIterable {
        case volume, scorciatoia, lavora, attesa, fatto, errore, screenshot, riunione, timer
        var colore: Color {
            switch self {
            case .volume, .scorciatoia, .screenshot: return Color(red: 0x8F / 255, green: 0xC7 / 255, blue: 1)
            case .riunione: return Color(red: 0xB4 / 255, green: 0x9C / 255, blue: 1)      // viola tenue: la riunione non è un allarme
            case .timer: return Color(red: 0xF2 / 255, green: 0xA4 / 255, blue: 0x4B / 255)
            case .lavora: return Color(red: 0x7F / 255, green: 0xA8 / 255, blue: 1)
            case .attesa: return Color(red: 0xF2 / 255, green: 0xA4 / 255, blue: 0x4B / 255)
            case .fatto: return Color(red: 0x5F / 255, green: 0xE3 / 255, blue: 0xA1 / 255)
            case .errore: return Color(red: 0xE0 / 255, green: 0x7A / 255, blue: 0x72 / 255)
            }
        }
        /// 26/11, luce viva: alone, linea, cuore più chiaro. I colori sono dei nostri temi.
        var tre: (alone: Color, linea: Color, cuore: Color) {
            func c(_ h: UInt32) -> Color { Color(red: Double(h >> 16 & 255) / 255, green: Double(h >> 8 & 255) / 255, blue: Double(h & 255) / 255) }
            switch self {
            case .volume, .screenshot, .lavora: return (c(0x3E6FE0), c(0x8FC7FF), c(0xE6F4FF))
            case .scorciatoia: return (c(0x8A8F9C), c(0xE9E6EC), c(0xFFFFFF))
            case .attesa, .timer: return (c(0xC25A12), c(0xF2A44B), c(0xFFE2B0))
            case .fatto: return (c(0x1E8C5A), c(0x5FE3A1), c(0xDFFFEE))
            case .errore: return (c(0xA8463F), c(0xE07A72), c(0xFFD9D4))
            case .riunione: return (c(0x6A55C8), c(0xB49CFF), c(0xEDE6FF))
            }
        }
        /// Quanto resta accesa; nil = finché dura lo stato (Claude lavora o aspetta).
        var durata: Double? {
            switch self {
            case .volume: return 0.9
            case .scorciatoia: return 0.6
            case .lavora: return 1.0     // 24/11, l'autore: niente banda accesa per tutto il lavoro, solo un lampo quando parte
            case .attesa: return nil
            case .fatto: return 1.6
            case .errore: return 1.2
            case .screenshot: return 0.9
            case .riunione: return 3.0
            case .timer: return 2.4
            }
        }
        var note: [Double] {
            switch self {
            case .volume: return [880]
            case .scorciatoia: return [1320]
            case .lavora: return []
            case .attesa: return [660, 880]
            case .fatto: return [660, 880, 1100]
            case .errore: return [330]
            case .screenshot: return [1046]
            case .riunione: return [523, 659, 784]
            case .timer: return [784, 784]
            }
        }
        var nome: String {
            switch self {
            case .volume: return T("Volume e luce", "Volume and brightness")
            case .scorciatoia: return T("Scorciatoie (⌘C, ⌘V, ⌘Z)", "Shortcuts (⌘C, ⌘V, ⌘Z)")
            case .lavora: return T("Claude al lavoro", "Claude working")
            case .attesa: return T("Claude aspetta il tuo ok", "Claude needs you")
            case .fatto: return T("Claude ha finito", "Claude finished")
            case .errore: return T("Test falliti", "Tests failed")
            case .screenshot: return T("Screenshot", "Screenshot")
            case .riunione: return T("Riunione che inizia", "Meeting starting")
            case .timer: return T("Timer finito", "Timer done")
            }
        }
    }

    // MARK: interruttori (spenta di serie)
    var accesa: Bool {
        get { UserDefaults.standard.bool(forKey: "luceReagisce") }
        set { UserDefaults.standard.set(newValue, forKey: "luceReagisce"); newValue ? avvia() : ferma() }
    }
    var suoni: Bool {
        get { UserDefaults.standard.object(forKey: "luceReagisceSuoni") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "luceReagisceSuoni") }
    }
    func eventoAcceso(_ e: Evento) -> Bool { UserDefaults.standard.object(forKey: "luceReagisce." + e.rawValue) as? Bool ?? true }
    func impostaEvento(_ e: Evento, _ on: Bool) { UserDefaults.standard.set(on, forKey: "luceReagisce." + e.rawValue) }

    // MARK: stato che la vista disegna
    @Published private(set) var evento: Evento?
    @Published private(set) var testo = ""
    @Published private(set) var stato = ""
    /// 26/11: quanto la luce ha corso lungo il bordo, da 0 (dentro il notch) a 1 (agli angoli).
    @Published private(set) var corsa: CGFloat = 0

    weak var store: AgentStore?
    /// 25/11, l'autore: "il nostro notch attuale non deve vedersi sotto". Mentre la luce è accesa l'isola di Pulsar sparisce
    /// in dissolvenza e la banda di vetro prende il suo posto; spenta la luce, l'isola torna. Lo collega main.swift.
    var velaIsola: ((Bool) -> Void)?
    private var win: NSPanel?
    private var monitors: [Any] = []
    private var cancella: DispatchWorkItem?
    private var guardaStore: AnyCancellable?
    private var ultimoFinito: [String: Double] = [:]
    private var avviata = false
    private var visteAlLavoro: Set<String> = []
    private var giroAppunti: Timer?
    private var appunti = NSPasteboard.general.changeCount
    private var volumeAscolto: (AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)?
    private var avviataIl = Date()
    private var schermate: NSMetadataQuery?
    private var schermateViste = 0

    func avvia() {
        guard accesa, !avviata else { return }
        avviata = true
        if let g = NSEvent.addGlobalMonitorForEvents(matching: [.systemDefined, .keyDown], handler: { [weak self] e in self?.tasto(e) }) { monitors.append(g) }
        guardaStore = store?.objectWillChange.sink { [weak self] in DispatchQueue.main.async { self?.guardaClaude() } }
        avviataIl = Date()
        // 24/11: il volume si ascolta dal cambio vero (CoreAudio), non dai tasti: vale anche per la barra, il Control Center e la Ghiera
        var a = AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                                           mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
        let dev = SystemVolume.device
        let blocco: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            DispatchQueue.main.async {
                guard let self, Date().timeIntervalSince(self.avviataIl) > 2 else { return }
                self.accendi(.volume, testo: Self.testoVolume())
            }
        }
        if AudioObjectAddPropertyListenerBlock(dev, &a, .main, blocco) == noErr { volumeAscolto = (dev, a, blocco) }
        // copia e taglia: cambia il contenuto degli appunti (niente tasti né permessi)
        appunti = NSPasteboard.general.changeCount
        giroAppunti = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
            guard let self else { return }
            let n = NSPasteboard.general.changeCount
            guard n != self.appunti else { return }
            self.appunti = n
            self.accendi(.scorciatoia, testo: T("Copiato", "Copied"))
        }
        giroAppunti?.tolerance = 0.1
        for s in store?.sessions ?? [] where s.status == "working" { visteAlLavoro.insert(s.id) }
        // screenshot: macOS segna le catture dello schermo (kMDItemIsScreenCapture), dovunque le salvi
        let q = NSMetadataQuery()
        q.predicate = NSPredicate(format: "kMDItemIsScreenCapture == 1 AND kMDItemContentCreationDate > %@", Date() as NSDate)
        q.searchScopes = [NSMetadataQueryLocalComputerScope]
        NotificationCenter.default.addObserver(forName: .NSMetadataQueryDidUpdate, object: q, queue: .main) { [weak self] _ in
            guard let self else { return }
            if q.resultCount > self.schermateViste { self.accendi(.screenshot, testo: T("Screenshot salvato", "Screenshot saved")) }
            self.schermateViste = q.resultCount
        }
        q.start(); schermate = q
        // le sessioni già finite all'avvio non accendono niente
        for s in store?.sessions ?? [] where s.status == "done" { ultimoFinito[s.id] = s.finished }
    }

    func ferma() {
        monitors.forEach { NSEvent.removeMonitor($0) }; monitors = []
        guardaStore = nil; avviata = false
        giroAppunti?.invalidate(); giroAppunti = nil
        schermate?.stop(); schermate = nil; schermateViste = 0
        if let (dev, a, b) = volumeAscolto { var a = a; AudioObjectRemovePropertyListenerBlock(dev, &a, .main, b); volumeAscolto = nil }
        spegni()
    }

    // MARK: eventi
    private func tasto(_ e: NSEvent) {
        if e.type == .systemDefined, e.subtype.rawValue == 8 {
            let codice = (e.data1 & 0xFFFF0000) >> 16
            let giu = ((e.data1 & 0x0000FF00) >> 8) == 0xA
            // NX_KEYTYPE_SOUND_UP 0, SOUND_DOWN 1, BRIGHTNESS_UP 2, BRIGHTNESS_DOWN 3, MUTE 7
            guard giu, codice == 2 || codice == 3 else { return }      // il volume arriva già da CoreAudio
            DispatchQueue.main.async { [weak self] in self?.accendi(.volume, testo: T("Luminosità", "Brightness")) }
            return
        }
        guard e.type == .keyDown, e.modifierFlags.intersection([.command, .control, .option]) == .command,
              let c = e.charactersIgnoringModifiers?.lowercased() else { return }
        // copia e taglia li dicono già gli appunti
        let parole = ["v": T("Incollato", "Pasted"), "z": T("Annullato", "Undone"), "s": T("Salvato", "Saved")]
        guard let p = parole[c] else { return }
        DispatchQueue.main.async { [weak self] in self?.accendi(.scorciatoia, testo: p) }
    }

    private static func testoVolume() -> String {
        if SystemVolume.muted { return T("Muto", "Muted") }
        let v = Int((Double(SystemVolume.level) * 100).rounded())
        return "Volume \(v)%"
    }

    /// Lo stato di Claude: aspetta (domanda o permesso) prima di tutto, poi finito o test falliti, poi al lavoro.
    private func guardaClaude() {
        guard let st = store else { return }
        let sessioni = st.sessions
        for s in sessioni where s.status == "done" && ultimoFinito[s.id] != s.finished {
            ultimoFinito[s.id] = s.finished
            if Date().timeIntervalSince1970 - s.finished < 10 {
                if s.tests_ok == false { accendi(.errore, testo: T("Test falliti", "Tests failed")) }
                else { accendi(.fatto, testo: T("Ecco fatto", "There you go")) }
                return
            }
        }
        let aspettano = sessioni.filter { $0.pending != nil || $0.question != nil }.count + (st.question != nil ? 1 : 0)
        if aspettano > 0 {
            accendi(.attesa, testo: "Claude", stato: aspettano == 1 ? T("ti aspetta", "needs you") : T("\(aspettano) ti aspettano", "\(aspettano) need you"))
            return
        }
        if evento == .attesa { spegni() }
        // un lampo solo quando una sessione comincia a lavorare
        let ora = Set(sessioni.filter { $0.status == "working" }.map(\.id))
        if !ora.subtracting(visteAlLavoro).isEmpty, evento == nil {
            accendi(.lavora, testo: "Claude", stato: T("al lavoro", "working"))
        }
        visteAlLavoro = ora
    }

    /// Accende la luce. Per volume e scorciatoie un evento nuovo ricomincia il conto; lo stato di Claude non si interrompe per un tasto.
    func accendi(_ e: Evento, testo: String, stato: String = "") {
        guard accesa, eventoAcceso(e) else { return }
        if (evento == .attesa) && e != .attesa && e != .fatto && e != .errore { return }
        let nuovo = evento != e
        mostraFinestra()
        velaIsola?(true)
        // 25/11: la parola cambia subito, senza dissolvenza (prima per 0,27 s si vedeva quella dell'evento precedente sopra la nuova)
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { self.testo = testo; self.stato = stato }
        withAnimation(.timingCurve(0.22, 1, 0.36, 1, duration: 0.42)) { self.evento = e }
        // la luce corre dal notch agli angoli frenando (circa mezzo secondo, come nel riferimento); la copia è un guizzo più corto
        if nuovo { withTransaction(t) { self.corsa = 0 } }
        withAnimation(.easeOut(duration: e == .scorciatoia ? 0.42 : 0.56)) { self.corsa = 1 }
        if suoni && (nuovo || e == .volume || e == .scorciatoia) { SuonoLuce.suona(e.note, piano: e == .scorciatoia) }
        cancella?.cancel()
        if let d = e.durata {
            let w = DispatchWorkItem { [weak self] in self?.spegni(); self?.guardaClaude() }
            cancella = w
            DispatchQueue.main.asyncAfter(deadline: .now() + d, execute: w)
        }
    }

    func spegni() {
        cancella?.cancel()
        // 26/11: prima la luce rientra nel notch, poi si chiude la banda
        withAnimation(.easeIn(duration: 0.45)) { corsa = 0 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, self.corsa == 0 else { return }
            withAnimation(.timingCurve(0.22, 1, 0.36, 1, duration: 0.3)) { self.evento = nil }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                if self?.evento == nil { self?.win?.orderOut(nil); self?.velaIsola?(false) }
            }
        }
    }

    // MARK: finestra sopra il notch
    private func mostraFinestra() {
        let s = NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main ?? NSScreen.screens[0]
        let alto: CGFloat = 150
        let f = NSRect(x: s.frame.minX, y: s.frame.maxY - alto, width: s.frame.width, height: alto)
        if win == nil {
            let w = NSPanel(contentRect: f, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            w.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 5)   // sopra l'isola (mainMenu + 3)
            w.isOpaque = false; w.backgroundColor = .clear; w.hasShadow = false
            w.ignoresMouseEvents = true
            w.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            w.contentView = NSHostingView(rootView: LuceVista(schermo: s))
            win = w
        }
        win?.setFrame(f, display: false)
        win?.orderFrontRegardless()
    }
}

// MARK: - La vista: banda, linea chiara, alone

private struct LuceVista: View {
    @ObservedObject var luce = LuceReagisce.shared
    let schermo: NSScreen
    @State private var respiro = false

    private var notchW: CGFloat {
        if schermo.safeAreaInsets.top > 0, let l = schermo.auxiliaryTopLeftArea, let r = schermo.auxiliaryTopRightArea {
            return schermo.frame.width - l.width - r.width
        }
        return 200
    }
    private var notchH: CGFloat { schermo.safeAreaInsets.top > 0 ? schermo.safeAreaInsets.top : 32 }

    /// Un'ala: razzo + parola a sinistra, stato a destra, la più larga delle due più il respiro ai lati.
    private var ala: CGFloat {
        let f = NSFont.systemFont(ofSize: 13), f2 = NSFont.systemFont(ofSize: 12)
        let sx = 14 + 8 + (luce.testo as NSString).size(withAttributes: [.font: f]).width
        let dx = (luce.stato as NSString).size(withAttributes: [.font: f2]).width
        return ceil(max(sx, dx, 40) + 28)
    }

    var body: some View {
        GeometryReader { g in
            let acceso = luce.evento != nil
            // 25/11, l'autore: "si allarga troppo in orizzontale inutilmente". Larga quanto serve: la parola sta nell'ala sinistra
            // accanto al notch fisico, lo stato nell'ala destra; le due ali sono uguali, così il notch resta al centro.
            let larga = acceso ? notchW + 2 * ala : notchW
            let h = notchH + (acceso ? 6 : 0)
            let colore = (luce.evento ?? .volume).colore
            let tre = (luce.evento ?? .volume).tre
            // 26/11, luce viva: due metà che partono dal centro sotto la banda e corrono agli angoli (trim). La copia arriva a metà.
            // 29/11, l'autore: "in alcuni casi il fascio luminoso non arriva fino ai bordi ma si interrompe". Era la copia, che
            // correva solo fino a metà apposta: ora ogni evento arriva agli angoli, la copia è solo più veloce.
            let fino = luce.corsa
            let sx = MetaBordo(larghezza: larga, altezza: h, destra: false), dx = MetaBordo(larghezza: larga, altezza: h, destra: true)
            ZStack(alignment: .top) {
                // alone largo, linea colorata, cuore chiaro. Respira solo la luce: la banda resta piena.
                ZStack(alignment: .top) {
                    ForEach([false, true], id: \.self) { d in
                        let m = d ? dx : sx
                        m.trim(from: 0, to: fino).stroke(tre.alone, style: StrokeStyle(lineWidth: 16, lineCap: .round)).blur(radius: 9)
                        m.trim(from: 0, to: fino).stroke(tre.linea, style: StrokeStyle(lineWidth: 5, lineCap: .round)).blur(radius: 2.5)
                        m.trim(from: 0, to: fino).stroke(tre.cuore, style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                    }
                }
                .opacity(acceso ? (luce.evento == .attesa ? (respiro ? 1 : 0.6) : 1) : 0)
                banda(larga: larga, h: h, colore: colore, acceso: acceso)
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .top)
        }
        .onChange(of: luce.evento) { e in
            if e == .attesa { withAnimation(.easeInOut(duration: 0.95).repeatForever(autoreverses: true)) { respiro = true } }
            else { withAnimation(.default) { respiro = false } }
        }
    }

    private func banda(larga: CGFloat, h: CGFloat, colore: Color, acceso: Bool) -> some View {
        HStack(spacing: 0) {
            HStack(spacing: 8) {
                Razzo(phase: .idle, pixel: 1.3, flame: 0.6).frame(width: 14, height: 20).clipped()
                Text(luce.testo).font(.system(size: 13, weight: .regular)).foregroundStyle(Color(white: 0.93)).lineLimit(1)
                    .id(luce.testo).transition(.identity)
            }
            .frame(maxWidth: .infinity, alignment: .center)
            Color.clear.frame(width: notchW)          // qui c'è il notch fisico
            // 24/11, l'autore: niente puntini colorati e niente mono. Lo stato in grigio, carattere normale.
            Text(luce.stato).font(.system(size: 12, weight: .regular)).foregroundStyle(Color(white: 0.93).opacity(0.55)).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .center)
        }
        .padding(.top, notchH > 32 ? notchH - 30 : 4)
        // 26/11, visto dall'autore nel reel ("un po' fuori"): la scritta compariva prima che la banda fosse aperta, fuori dal nero
        // e sopra il razzo, e restava sul bordo mentre si chiudeva. Ora entra quando la banda è aperta (dopo 0,3 s), esce di colpo,
        // e comunque è tagliata dentro la banda.
        // 26/11: il razzo scivolava sopra le lettere ("Volu🚀me") perché il contenuto seguiva la banda mentre si allargava
        // (0,42 s) e la scritta entrava già a 0,3 s. Ora il contenuto non segue l'animazione della larghezza ed entra a banda ferma.
        .transaction { $0.animation = nil }
        .opacity(acceso ? 1 : 0)
        .animation(acceso ? .easeOut(duration: 0.15).delay(0.45) : nil, value: acceso)
        .frame(width: larga, height: h)
        .clipped()
        // 25/11, l'autore, dopo il vetro: "si vede il notch fisico scuro, non mi piace". La banda è nera come il notch,
        // così notch e banda sono una forma sola (come nel riferimento). Le isole doppie non ci sono più: l'isola sparisce.
        .background(FormaBanda(larghezza: larga, altezza: h).fill(Color.black).frame(width: larga + 2 * FormaBanda.spalla), alignment: .top)
    }
}

/// 26/11: la banda come il notch vero, con le spalle tonde (curva concava verso il bordo alto) e gli angoli bassi tondi.
private struct FormaBanda: Shape {
    static let spalla: CGFloat = 12
    var larghezza: CGFloat, altezza: CGFloat
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(larghezza, altezza) }
        set { larghezza = newValue.first; altezza = newValue.second }
    }
    func path(in r: CGRect) -> Path {
        let sp = Self.spalla, rr: CGFloat = 10, x0 = r.midX - larghezza / 2, x1 = r.midX + larghezza / 2, y = altezza
        var p = Path()
        p.move(to: CGPoint(x: x0 - sp, y: 0))
        p.addQuadCurve(to: CGPoint(x: x0, y: sp), control: CGPoint(x: x0, y: 0))
        p.addLine(to: CGPoint(x: x0, y: y - rr))
        p.addQuadCurve(to: CGPoint(x: x0 + rr, y: y), control: CGPoint(x: x0, y: y))
        p.addLine(to: CGPoint(x: x1 - rr, y: y))
        p.addQuadCurve(to: CGPoint(x: x1, y: y - rr), control: CGPoint(x: x1, y: y))
        p.addLine(to: CGPoint(x: x1, y: sp))
        p.addQuadCurve(to: CGPoint(x: x1 + sp, y: 0), control: CGPoint(x: x1, y: 0))
        p.closeSubpath()
        return p
    }
}

/// Metà del bordo acceso: dal centro sotto la banda, lungo il fondo, su per la spalla tonda e lungo il bordo alto fino all'angolo.
private struct MetaBordo: Shape {
    var larghezza: CGFloat, altezza: CGFloat, destra: Bool
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(larghezza, altezza) }
        set { larghezza = newValue.first; altezza = newValue.second }
    }
    func path(in r: CGRect) -> Path {
        let sp = FormaBanda.spalla, rr: CGFloat = 10, s: CGFloat = destra ? 1 : -1
        let c = r.midX, xb = c + s * larghezza / 2, y = altezza, fine = destra ? r.maxX : r.minX
        var p = Path()
        p.move(to: CGPoint(x: c, y: y))
        p.addLine(to: CGPoint(x: xb - s * rr, y: y))
        p.addQuadCurve(to: CGPoint(x: xb, y: y - rr), control: CGPoint(x: xb, y: y))
        p.addLine(to: CGPoint(x: xb, y: sp))
        p.addQuadCurve(to: CGPoint(x: xb + s * sp, y: 0.8), control: CGPoint(x: xb, y: 0.8))
        p.addLine(to: CGPoint(x: fine, y: 0.8))
        return p
    }
}

// MARK: - Suoni: note sinusoidali morbide, fatte al volo (niente file)

enum SuonoLuce {
    private static var vivi: [NSSound] = []
    static func suona(_ note: [Double], piano: Bool) {
        guard !note.isEmpty else { return }
        let sr = 44_100.0, passo = 0.11, coda = 0.35
        let n = Int(sr * (passo * Double(note.count - 1) + coda + 0.05))
        var campioni = [Float](repeating: 0, count: n)
        let vol: Float = piano ? 0.10 : 0.22
        for (i, f) in note.enumerated() {
            let inizio = Int(sr * passo * Double(i))
            for k in 0..<Int(sr * coda) where inizio + k < n {
                let t = Double(k) / sr
                let att = min(1, t / 0.015)
                let dec = exp(-t / 0.075)
                campioni[inizio + k] += vol * Float(att * dec * sin(2 * .pi * f * t))
            }
        }
        var dati = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; dati.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: UInt16) { var x = v.littleEndian; dati.append(Data(bytes: &x, count: 2)) }
        dati.append("RIFF".data(using: .ascii)!); u32(UInt32(36 + n * 2)); dati.append("WAVEfmt ".data(using: .ascii)!)
        u32(16); u16(1); u16(1); u32(UInt32(sr)); u32(UInt32(sr) * 2); u16(2); u16(16)
        dati.append("data".data(using: .ascii)!); u32(UInt32(n * 2))
        for c in campioni { var s = Int16(max(-1, min(1, c)) * 32767).littleEndian; dati.append(Data(bytes: &s, count: 2)) }
        guard let suono = NSSound(data: dati) else { return }
        vivi.append(suono); if vivi.count > 6 { vivi.removeFirst() }
        suono.play()
    }
}
