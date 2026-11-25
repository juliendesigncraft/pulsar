// Pulsar — il pannello a schede della barra dei menu (12/11/2026, ondata 1 di VORSSAINT.md).
// l'autore: "il menù a comparsa ridurlo affinché risulti così" (reel dell'app del notch a schede). Al posto del menu
// lungo, un pannello con la punta sotto l'icona: largo 300 pt, in alto le schede a icone, sotto righe a card.
// Le voci NON sono riscritte: il pannello legge il menu completo che Pulsar costruiva già (buildFullMenu) e ogni riga
// manda la stessa azione della voce di menu, con la voce come mittente. Così nessuna funzione si perde e le voci nuove
// del menu compaiono da sole nella scheda giusta. Il vecchio menu resta in fondo: "Menu completo".
// I colori vengono da Volta (Core/Tema.swift): Carbone, Dark Matte o White Matte, come il resto di Pulsar.
import AppKit
import SwiftUI

// MARK: - Dati

/// Una riga: una voce del menu completo, oppure un tasto rapido (QuickTile).
struct VocePannello: Identifiable {
    let id = UUID()
    let titolo: String
    let simbolo: String?            // SF Symbol, per i tasti rapidi
    let immagine: NSImage?          // l'immagine della voce di menu (icone delle app, cartelle)
    let acceso: Bool?               // nil = azione, non interruttore
    let nascosta: Bool              // le app in background spente: si vedono solo con "Mostra spente"
    let figli: [VocePannello]       // le voci con sottomenu (Altre cartelle…)
    let esegui: () -> Void
}

struct GruppoPannello: Identifiable {
    let id = UUID()
    let titolo: String?
    let voci: [VocePannello]
}

struct SchedaPannello: Identifiable {
    let id: String
    let titolo: String
    let simbolo: String
    let gruppi: [GruppoPannello]
    /// 13/11: le schede con una vista loro (Sistema, Rete, Manutenzione) e la loro altezza massima.
    var vista: AnyView? = nil
    var altezza: CGFloat = 400
}

struct DatiPannello {
    var schede: [SchedaPannello]
    var piede: [VocePannello]       // Impostazioni, Licenza, Esci… (le voci fuori sezione)
    /// 18/11, l'autore: "Check for Updates" nel piede con altre quattro voci finiva troncato. Ha una riga sua, sopra il piede.
    var aggiorna: VocePannello? = nil
}

// MARK: - Dal menu alle schede

enum LettorePannello {
    /// Trasforma una voce di menu in riga. `chiudi` chiude il pannello prima delle azioni che aprono finestre.
    static func voce(_ item: NSMenuItem, chiudi: @escaping () -> Void, ricarica: @escaping () -> Void) -> VocePannello? {
        if item.isSeparatorItem || item.view != nil { return nil }       // le righe disegnate a mano (Mostra tutte) le rifà il pannello
        let figli = item.submenu?.items.compactMap { voce($0, chiudi: chiudi, ricarica: ricarica) } ?? []
        let interruttore = item.state == .on || (item.state == .off && item.action != nil && figli.isEmpty && Self.sembraInterruttore(item))
        return VocePannello(
            titolo: item.title,
            simbolo: nil,
            immagine: item.image,
            acceso: interruttore ? item.state == .on : nil,
            nascosta: item.isHidden,
            figli: figli,
            esegui: {
                guard let a = item.action else { return }
                if interruttore {
                    NSApp.sendAction(a, to: item.target, from: item)
                    // lo stato nuovo si legge rifacendo il menu, un attimo dopo (alcune azioni lanciano comandi)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: ricarica)
                } else {
                    chiudi()
                    DispatchQueue.main.async { NSApp.sendAction(a, to: item.target, from: item) }
                }
            })
    }

    /// Le voci di menu con la spunta possibile (toggle in main.swift) hanno sempre uno stato; quelle d'azione hanno
    /// l'immagine e lo stato .off. Si distinguono dal fatto che il menu le crea con `toggle(...)`: segnate qui.
    static func sembraInterruttore(_ item: NSMenuItem) -> Bool { item.identifier?.rawValue == "pulsar.interruttore" }

    /// Il menu completo (con le intestazioni in maiuscolo) diviso in sezioni: (intestazione o nil, voci).
    static func sezioni(_ menu: NSMenu) -> [(String?, [NSMenuItem])] {
        var out: [(String?, [NSMenuItem])] = []
        var titolo: String? = nil
        var voci: [NSMenuItem] = []
        func chiudiSezione() { if titolo != nil || !voci.isEmpty { out.append((titolo, voci)) }; titolo = nil; voci = [] }
        for item in menu.items {
            if item.isSeparatorItem { chiudiSezione(); continue }
            // il conteggio tra parentesi ("APP IN BACKGROUND (2 attive / 3)") ha lettere minuscole: si guarda solo il nome
            let t = item.title.components(separatedBy: "(").first ?? item.title
            let intestazione = !item.isEnabled && item.action == nil && item.submenu == nil && item.view == nil
                && t == t.uppercased() && t.rangeOfCharacter(from: .letters) != nil
            if intestazione { chiudiSezione(); titolo = item.title; continue }
            voci.append(item)
        }
        chiudiSezione()
        return out
    }
}

// MARK: - Stato

final class StatoPannello: ObservableObject {
    @Published var dati = DatiPannello(schede: [], piede: [])
    @Published var scheda = "rapidi"
    @Published var mostraSpente = false
    @Published var vetro = false
}

// MARK: - Il pannello

final class PannelloBarra: NSObject, NSPopoverDelegate {
    static let shared = PannelloBarra()
    let stato = StatoPannello()
    private let popover = NSPopover()
    /// L'ancora invisibile per quando la barra dei menu è nascosta (app a tutto schermo).
    private lazy var ancora: NSPanel = {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false; p.ignoresMouseEvents = true
        p.level = .statusBar; p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        p.contentView = NSView()
        return p
    }()
    /// AppDelegate dà i dati freschi a ogni apertura (stessi stati del menu).
    var fornisci: (() -> DatiPannello)?
    var aperto: Bool { popover.isShown }

    private override init() {
        super.init()
        // 13/11, l'autore: "quando cambio tema o schiaccio una voce, il menu si chiude". Con .transient macOS lo chiudeva
        // a ogni cambio d'aspetto o d'app attiva. Ora lo chiude Pulsar: clic fuori dal pannello, Esc, o una voce che apre altro.
        popover.behavior = .applicationDefined
        popover.animates = true
        popover.delegate = self
        let host = NSHostingController(rootView: VistaPannello(stato: stato))
        host.sizingOptions = [.preferredContentSize]
        popover.contentViewController = host
    }

    func mostra(da bottone: NSStatusBarButton) {
        ultimoBottone = bottone
        ricarica()
        popover.appearance = NSAppearance(named: Theme.light ? .aqua : .darkAqua)
        // Con un'app a tutto schermo la barra dei menu è nascosta e l'icona sta fuori dallo schermo (misurato il 12/11:
        // il pannello finiva in alto a sinistra). Allora ci si attacca a un'ancora invisibile nello stesso punto, sotto la barra.
        // 13/11, l'autore: "la terza sezione si sposta a sinistra dello schermo". La scheda App accende e spegne app che
        // hanno un'icona nella barra: quando una compare o sparisce l'icona di Pulsar scivola e il pannello la seguiva.
        // Ora ci si attacca sempre all'ancora, ferma dove stava l'icona all'apertura.
        if let f = bottone.window?.frame, let sc = NSScreen.screens.first(where: { $0.frame.contains(NSPoint(x: f.midX, y: $0.frame.midY)) }) {
            let nascosta = f.minY >= sc.frame.maxY - 1     // l'icona sta sopra il bordo dello schermo: barra nascosta
            let y = nascosta ? sc.frame.maxY - 34 : f.minY
            ancora.setFrame(NSRect(x: f.minX, y: y, width: f.width, height: 2), display: false)
            ancora.orderFrontRegardless()
            popover.show(relativeTo: ancora.contentView!.bounds, of: ancora.contentView!, preferredEdge: .minY)
        } else {
            popover.show(relativeTo: bottone.bounds, of: bottone, preferredEdge: .minY)
        }
        colora()
        popover.contentViewController?.view.window?.makeKey()
        mettiGuardiani()
    }

    func chiudi() { popover.performClose(nil) }
    /// 14/11, reel 71: il riquadro del contenuto sullo schermo (senza la punta), per portarci il puntatore finto.
    var cornice: NSRect? {
        guard popover.isShown, let v = popover.contentViewController?.view, let w = v.window else { return nil }
        return w.convertToScreen(v.convert(v.bounds, to: nil))
    }

    private var guardiani: [Any] = []
    /// Clic in un'altra app o in un'altra finestra di Pulsar, o Esc: si chiude. I clic dentro il pannello no.
    private func mettiGuardiani() {
        togliGuardiani()
        if let g = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in self?.chiudi() }) { guardiani.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown], handler: { [weak self] e in
            guard let self, self.popover.isShown else { return e }
            if e.type == .keyDown { if e.keyCode == 53 { self.chiudi(); return nil }; return e }      // Esc
            let mio = self.popover.contentViewController?.view.window
            if e.window !== mio && e.window !== self.ultimoBottone?.window { self.chiudi() }
            return e
        }) { guardiani.append(l) }
    }
    private func togliGuardiani() { guardiani.forEach(NSEvent.removeMonitor); guardiani = [] }

    private weak var ultimoBottone: NSStatusBarButton?
    /// Riapre il pannello su una scheda (dopo una finestra di scelta, come Disinstalla).
    func riapriSu(_ scheda: String) {
        stato.scheda = scheda
        if let b = ultimoBottone, !popover.isShown { mostra(da: b) }
    }

    func ricarica() {
        guard let f = fornisci else { return }
        let t0 = Date()
        stato.dati = f()
        ultimoTempo = Date().timeIntervalSince(t0)
    }
    /// Quanto ci ha messo l'ultima preparazione delle schede (secondi), per le prove: pulsar://pannello?tempo=1
    private(set) var ultimoTempo: TimeInterval = 0

    /// La cornice del popover (punta compresa) prende il fondo del tema: senza, macOS mette il suo vetro.
    private func colora() {
        guard let cornice = popover.contentViewController?.view.superview else { return }
        cornice.wantsLayer = true
        // 12/11, l'autore: "gli effetti vetro sui menu, se sono attivati". Acceso: il fondo del tema al 72% sopra il vetro di macOS.
        let vetro = Impostazioni.bool(.vetroPannelli)
        // 16/11, l'autore: "il glass effect è molto scarso". Col 72% il vetro non si vedeva. Lingua vetro 27: la cornice
        // è vetro tinto (velo al 38%, il popover su macOS 27 è già Liquid Glass e segue il cursore Chiaro/Tinto del sistema),
        // le righe restano piene (s.card) per leggere bene.
        // 16/11 notte, l'autore: "il glass ci sta molto, mi piace, ma quel nero/grigio è un po' meno Carbon": il vetro di sistema
        // schiarisce il 20% di #121013 verso il grigio. Al vetro scuro si dà il nero più scuro di Carbone (#0F0D10) al 34%.
        let tinta = Theme.light ? NSColor(Volta.Scala(chiaro: true).body).withAlphaComponent(vetro ? 0.2 : 1)
                                : (vetro ? NSColor(srgbRed: 0x0F/255, green: 0x0D/255, blue: 0x10/255, alpha: 0.34) : NSColor(Volta.Scala(chiaro: false).body))
        // 18/11: tema Mac. Col vetro la cornice è il vetro di macOS senza tinta; senza, il fondo delle finestre del Mac
        let tintaMac = vetro ? NSColor.clear : NSColor.windowBackgroundColor
        cornice.layer?.backgroundColor = (Theme.mode == .mac ? tintaMac : tinta).cgColor   // 16/11 sera, l'autore: "il vetro è ancora poco, alzalo": 38% → 20%
        stato.vetro = vetro
    }

    func popoverDidClose(_ notification: Notification) { stato.mostraSpente = false; ancora.orderOut(nil); togliGuardiani() }

    /// Dopo un cambio di tema: colori e cornice nuovi senza chiudere.
    func ritinge() {
        guard popover.isShown else { return }
        popover.appearance = NSAppearance(named: Theme.light ? .aqua : .darkAqua)
        colora(); ricarica()
    }
}

// MARK: - Viste

struct VistaPannello: View {
    @ObservedObject var stato: StatoPannello
    @ObservedObject private var look = GhieraLook.shared
    /// Le foto (pulsar://foto-pannello) passano il tema da fotografare; dal vivo vale quello in uso.
    var forza: Volta.Scala? = nil
    private var s: Volta.Scala { forza ?? Volta.Scala(chiaro: Theme.light) }
    private var chiaro: Bool { s.chiaro }

    var body: some View {
        let schede = stato.dati.schede
        let attiva = schede.first { $0.id == stato.scheda } ?? schede.first
        VStack(spacing: 0) {
            // il segno di Pulsar in alto, piccolo
            Image(nsImage: Icons.toggle()).renderingMode(.template).resizable().scaledToFit()
                .frame(width: 22, height: 22).foregroundStyle(s.t1)
                .padding(.top, 14).padding(.bottom, 12)
            barraSchede(schede, attiva: attiva?.id)
            if let a = attiva {
                HStack {
                    Text(a.titolo.uppercased()).font(.system(size: 10, weight: .medium)).tracking(1.1).foregroundStyle(s.t3)
                    Spacer()
                }
                .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 8)
                // 21/11, l'autore: "guarda il menu a comparsa del wifi, tutto glass, le sezioni sono divise da linee e ci sono icone
                // e colori contrastanti... uniformiamo". Righe sul vetro senza rettangoli, una linea sottile tra i gruppi.
                let righe = VStack(alignment: .leading, spacing: 2) {
                    if let v = a.vista { v } else {
                        ForEach(Array(a.gruppi.enumerated()), id: \.element.id) { i, g in
                            if i > 0 { separatore }
                            gruppo(g)
                        }
                    }
                }
                .padding(.horizontal, 12).padding(.bottom, 4)
                if forza != nil {
                    righe        // le foto: ImageRenderer non disegna dentro una ScrollView
                } else if a.vista != nil {
                    ScrollView(.vertical, showsIndicators: false) { righe }.frame(height: a.altezza)
                } else {
                    ScrollView(.vertical, showsIndicators: false) { righe }
                        .frame(height: min(400, altezza(a)))
                }
            }
            if let a = stato.dati.aggiorna { rigaAggiorna(a) }
            rigaFeedback
            piede
        }
        .frame(width: 300)
        .background(stato.vetro && forza == nil ? Color.clear : s.body)
        .environment(\.colorScheme, chiaro ? .light : .dark)
        .environment(\.matte, s)          // 13/11: le schede con una vista loro prendono la stessa scala
    }

    /// L'altezza delle righe di una scheda (36 pt + 6 di spazio, i titoli dei gruppi 23 pt), così il pannello è alto quanto serve.
    private func altezza(_ a: SchedaPannello) -> CGFloat {
        var h: CGFloat = 4
        for (i, g) in a.gruppi.enumerated() {
            if i > 0 { h += 13 }                  // la linea tra i gruppi
            if g.titolo != nil { h += 23 }
            let n = g.voci.filter { !$0.nascosta || stato.mostraSpente }.count
            h += CGFloat(n) * 40
            if g.voci.contains(where: \.nascosta) { h += 32 }
        }
        return h
    }

    private func barraSchede(_ schede: [SchedaPannello], attiva: String?) -> some View {
        HStack(spacing: 2) {
            ForEach(schede) { sc in
                Button { stato.scheda = sc.id; stato.mostraSpente = false } label: {
                    // 21/11, l'autore: "anche qui in alto, al posto del rettangolo, una linea sotto?". La scheda attiva si vede
                    // dall'icona piena di luce e da un trattino sotto; spente in grigio.
                    Image(systemName: sc.simbolo).font(.system(size: 13, weight: .regular))
                        .foregroundStyle(sc.id == attiva ? s.t1 : s.t3)
                        .frame(maxWidth: .infinity).frame(height: 28)
                        .overlay(alignment: .bottom) {
                            Capsule().fill(s.t1).frame(width: 12, height: 2).opacity(sc.id == attiva ? 1 : 0).offset(y: 4)
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(sc.titolo)
            }
        }
        .padding(4)
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
        .overlay(alignment: .bottom) { Rectangle().fill(s.t1.opacity(chiaro ? 0.10 : 0.09)).frame(height: 1).padding(.horizontal, 18) }
    }

    /// La linea tra due gruppi, come nei menu di macOS: un filo appena più chiaro del vetro, rientrato dai bordi.
    private var separatore: some View {
        Rectangle().fill(s.t1.opacity(chiaro ? 0.10 : 0.09)).frame(height: 1).padding(.horizontal, 6).padding(.vertical, 6)
    }

    @ViewBuilder private func gruppo(_ g: GruppoPannello) -> some View {
        if let t = g.titolo {
            Text(t).font(.system(size: 11.5, weight: .medium)).foregroundStyle(s.t3).padding(.leading, 6).padding(.top, 2).padding(.bottom, 2)
        }
        let visibili = g.voci.filter { !$0.nascosta || stato.mostraSpente }
        ForEach(visibili) { v in RigaPannello(voce: v, s: s) }
        let spente = g.voci.filter(\.nascosta).count
        if spente > 0 {
            Button { stato.mostraSpente.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: stato.mostraSpente ? "chevron.up" : "chevron.down").font(.system(size: 10))
                    Text(stato.mostraSpente ? T("Riduci", "Show less") : T("Mostra spente (\(spente))", "Show stopped (\(spente))"))
                        .font(.system(size: 11.5))
                    Spacer()
                }
                .foregroundStyle(s.t2).padding(.horizontal, 6).frame(height: 26).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    /// 18/11, l'autore: "una voce carina che dice di messaggiarmi per feedback e per aggiungere cose che vorrebbero vedere".
    private var rigaFeedback: some View {
        Button {
            let oggetto = "Pulsar feedback".addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "Pulsar"
            if let u = URL(string: "mailto:juliendesigncraft@gmail.com?subject=\(oggetto)") { NSWorkspace.shared.open(u) }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "bubble.left.and.text.bubble.right").font(.system(size: 12, weight: .regular))
                Text(T("Un'idea o un problema? Scrivimi", "An idea or a problem? Write to me")).font(.system(size: 12)).lineLimit(1)
            }
            .foregroundStyle(s.t2)
            .frame(maxWidth: .infinity).frame(height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("juliendesigncraft@gmail.com")
    }

    private func rigaAggiorna(_ v: VocePannello) -> some View {
        Button(action: v.esegui) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.down.circle").font(.system(size: 12, weight: .regular))
                Text(v.titolo).font(.system(size: 12)).lineLimit(1)
            }
            .foregroundStyle(s.t2)
            .frame(maxWidth: .infinity).frame(height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.top, 6)
    }

    /// 18/11, l'autore: le voci del piede erano solo testo, tagliate ("...stra dimostrazione") e Esci non si trovava.
    /// Ora caselle uguali con icona sopra ed etichetta di una parola: non si tagliano in nessuna lingua.
    private var piede: some View {
        HStack(spacing: 4) {
            ForEach(stato.dati.piede) { v in
                Button(action: v.esegui) {
                    VStack(spacing: 4) {
                        Image(systemName: v.simbolo ?? "circle").font(.system(size: 14, weight: .regular))
                        Text(v.titolo).font(.system(size: 10.5)).lineLimit(1).minimumScaleFactor(0.75)
                    }
                    .foregroundStyle(s.t2)
                    .frame(maxWidth: .infinity).frame(height: 44)
                    .contentShape(Rectangle())     // 21/11: niente riquadro, come il resto del pannello (menu Wi-Fi)
                }
                .buttonStyle(.plain)
                .help(v.titolo)
            }
        }
        .padding(.top, 4).padding(.bottom, 12).padding(.horizontal, 12)
        .overlay(alignment: .top) { Rectangle().fill(s.t1.opacity(chiaro ? 0.10 : 0.09)).frame(height: 1).padding(.horizontal, 18) }
    }
}

private struct RigaPannello: View {
    /// 18/11, l'autore: "non ci dovrebbe essere un po' di glass anche nelle voci singole?". Nel tema Mac col vetro le righe sono
    /// veli come i moduli del Centro di Controllo (bianco sul chiaro, chiaro leggero sullo scuro): il vetro si vede anche dentro.
    /// Negli altri temi restano quasi piene (lingua vetro 27: si legge, il fondo scuro nasconde la differenza).
    static func fondoRiga(_ s: Volta.Scala, sopra: Bool) -> Color {
        let vetro = Impostazioni.bool(.vetroPannelli)
        if s.mac && vetro { return Theme.light ? Color.white.opacity(sopra ? 0.62 : 0.42) : Color.white.opacity(sopra ? 0.14 : 0.08) }
        return (sopra ? s.card2 : s.card).opacity(vetro ? 0.86 : 1)
    }

    let voce: VocePannello
    let s: Volta.Scala
    @State private var sopra = false
    @State private var aperta = false

    var body: some View {
        VStack(spacing: 4) {
            Button {
                if voce.figli.isEmpty { voce.esegui() } else { withAnimation(.easeOut(duration: 0.18)) { aperta.toggle() } }
            } label: {
                HStack(spacing: 10) {
                    disco
                    Text(voce.titolo).font(.system(size: 12.5, weight: .regular)).foregroundStyle(s.t1).lineLimit(1)
                    Spacer(minLength: 6)
                    if let on = voce.acceso {
                        InterruttorePannello(on: on, s: s)
                    } else if !voce.figli.isEmpty {
                        Image(systemName: aperta ? "chevron.up" : "chevron.down").font(.system(size: 10, weight: .medium)).foregroundStyle(s.t3)
                    } else {
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .medium)).foregroundStyle(s.t3)
                    }
                }
                .padding(.horizontal, 6).frame(height: 38)
                // 21/11: niente rettangolo per riga (menu Wi-Fi di macOS). Solo al passaggio un velo leggero, come i menu di sistema.
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(s.t1.opacity(sopra ? (s.chiaro ? 0.07 : 0.08) : 0)))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { sopra = $0 }
            if aperta {
                ForEach(voce.figli) { f in RigaPannello(voce: f, s: s).padding(.leading, 14) }
            }
        }
    }

    /// 21/11: l'icona sta in un disco da 26 pt come nel menu Wi-Fi: pieno col colore d'accento del Mac e glifo bianco quando
    /// la voce è accesa, grigio con glifo chiaro altrimenti. Le icone vere (app, cartelle) restano come sono, senza disco.
    @ViewBuilder private var disco: some View {
        // 21/11: misurato sul menu Wi-Fi dell'autore (accento di sistema Grafite): il disco acceso è il blu di sistema (#3F8FF7),
        // non l'accento. Le icone di app e cartelle (immagini a colori) restano senza disco, come le reti nel menu Wi-Fi.
        // 21/11 dopo, l'autore: "le icone magari non blu ma carbon? Un po' più scure?". Monocromo come le scelte di Carbone:
        // acceso = disco chiaro #E9E6EC col glifo scuro (nel chiaro: inchiostro col glifo bianco); spento = disco scuro #221F24.
        let on = voce.acceso == true
        // Ogni tema coi suoi colori (l'autore: "anche agli altri temi adattati ai rispettivi colori"): acceso = il pieno delle
        // scelte del tema (Carbone #E9E6EC) col suo testo; spento = il colore delle card del tema (Carbone #1C191D).
        // nei temi chiari l'acceso è l'inchiostro del tema col glifo chiaro: l'azzurrino delle scelte si confondeva coi dischi spenti
        let pieno = s.chiaro ? s.t1 : s.prim
        let vuoto = s.card
        let glifoOn = s.chiaro ? s.body : s.primT
        let fondo = Circle().fill(on ? pieno : vuoto)
        if let n = voce.simbolo {
            Image(systemName: n).font(.system(size: 12, weight: .regular))
                .foregroundStyle(on ? glifoOn : s.t1.opacity(0.85))
                .frame(width: 26, height: 26).background(fondo)
        } else if let im = voce.immagine, im.isTemplate {
            Image(nsImage: im).renderingMode(.template).resizable().scaledToFit().frame(width: 14, height: 14)
                .foregroundStyle(on ? glifoOn : s.t1.opacity(0.85))
                .frame(width: 26, height: 26).background(fondo)
        } else {
            icona.frame(width: 22, height: 22).frame(width: 26, height: 26)
        }
    }

    @ViewBuilder private var icona: some View {
        if let n = voce.simbolo {
            Image(systemName: n).font(.system(size: 13)).foregroundStyle(s.t2)
        } else if let im = voce.immagine {
            if im.isTemplate {
                Image(nsImage: im).renderingMode(.template).foregroundStyle(s.t2)
            } else if let cg = im.cgImage(forProposedRect: nil, context: nil, hints: [.ctm: AffineTransform(scale: 2)]) {
                // le icone di app e cartelle si disegnano in pixel: così escono anche nelle foto (ImageRenderer)
                Image(decorative: cg, scale: 2).resizable().interpolation(.high).scaledToFit()
            } else {
                Image(nsImage: im).resizable().scaledToFit()
            }
        } else {
            Color.clear
        }
    }
}

/// Interruttore monocromo (Carbone): binario chiaro e pallino scuro acceso, binario grigio e pallino grigio spento.
private struct InterruttorePannello: View {
    let on: Bool
    let s: Volta.Scala
    var body: some View {
        ZStack(alignment: on ? .trailing : .leading) {
            // 18/11: nel tema Mac l'interruttore è quello di macOS: pista grigia di sistema, pallino sempre bianco con un filo d'ombra
            Capsule().fill(on ? s.prim : s.mac ? Color(nsColor: .systemFill) : s.t3.opacity(0.45)).frame(width: 30, height: 18)
            Circle().fill(s.mac ? Color.white : on ? s.primT : s.t2).frame(width: 14, height: 14)
                .shadow(color: .black.opacity(s.mac ? 0.22 : 0), radius: 1, y: 0.5).padding(2)
        }
        .animation(.easeOut(duration: 0.15), value: on)
    }
}

// MARK: - Foto (12/11): ogni scheda in ogni tema, PNG a scala 2, senza aprire il pannello
// pulsar://foto-pannello → Cartelle.dati/foto-pannello/<scheda>-<tema>.png. Servono a controllare il tema senza cliccare.
enum FotoPannello {
    @MainActor static func scatta(dati: DatiPannello, in cartella: URL) {
        try? FileManager.default.createDirectory(at: cartella, withIntermediateDirectories: true)
        for tema in PulsarTema.allCases {
            let scala = Volta.Scala(chiaro: tema.chiaro, carbone: tema == .carbone)
            for sc in dati.schede {
                let st = StatoPannello(); st.dati = dati; st.scheda = sc.id
                let r = ImageRenderer(content: VistaPannello(stato: st, forza: scala))
                r.scale = 2
                guard let im = r.nsImage, let tiff = im.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                      let png = rep.representation(using: .png, properties: [:]) else { continue }
                try? png.write(to: cartella.appendingPathComponent("\(sc.id)-\(tema.rawValue).png"))
            }
        }
    }

    /// 17/11: una sola scheda in Carbone, per i video (pulsar://pannello?foto=raffica): file <scheda>-NN.png.
    @MainActor static func scattaUna(dati: DatiPannello, scheda: String, numero: Int, in cartella: URL) {
        try? FileManager.default.createDirectory(at: cartella, withIntermediateDirectories: true)
        let st = StatoPannello(); st.dati = dati; st.scheda = scheda
        let r = ImageRenderer(content: VistaPannello(stato: st, forza: Volta.Scala(chiaro: false, carbone: true)))
        r.scale = 2
        guard let im = r.nsImage, let tiff = im.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: cartella.appendingPathComponent(String(format: "%@-%02d.png", scheda, numero)))
    }
}
