// Pagina Aspetto: la sezione TEMA del menu. Dark Matte e White Matte con lo stesso metodo della voce TEMA
// (FinestraImpostazioni.scegliTema, collegato da AppDelegate a scegliTema, come setTema), l'aspetto Sfondo come
// "Altri aspetti di Pulsar" (AgentModule.mode, come setAgentLook) e l'accento dello Sfondo (WallpaperTint.useWallAccent,
// come setWallAccent). Nessun "Acceso": è una scelta, non un servizio che gira.
// "Rimetti ghiere e colonna al loro posto" sta nella pagina Ghiere (e in Claude Code quando le Ghiere sono bloccate).
import SwiftUI

struct PaginaAspetto: View {
    @ObservedObject private var look = GhieraLook.shared
    @Environment(\.matte) private var m
    @Environment(\.fotoImpostazioni) private var foto
    @Environment(\.fotoBloccato) private var fotoBloccato

    var body: some View {
        // nelle foto l'aspetto scelto è quello della foto, non quello salvato
        let modo: AgentMode = foto ? (m.chiaro ? .bianco : .notte) : look.mode
        SeLicenzaCambia {
            if moduloBloccato("temi", foto: fotoBloccato) {
                PaginaBloccata(nome: PaginaImpostazioni.aspetto.titolo,
                               riga: Self.rigaBloccata,
                               prodotto: RegistroModuli.shared.prodotto(di: "temi") ?? .complete)
            } else {
                PaginaRileggi { PaginaCornice(titolo: PaginaImpostazioni.aspetto.titolo) {
                    GruppoImpostazioni(T("Tema  ⌃⌥L", "Theme  ⌃⌥L")) {
                        // come nel menu: uno dei due è scelto solo se l'aspetto di Pulsar è un Matte
                        RigaScelta(T("Tema", "Theme"), opzioni: PulsarTema.allCases.map { (id: $0.rawValue, titolo: $0.title) },
                                   valore: { foto ? (m.chiaro ? PulsarTema.whiteMatte : m.carbone ? PulsarTema.carbone : PulsarTema.darkMatte).rawValue : Self.temaScelto() }) { raw in
                            if let t = PulsarTema(rawValue: raw) { FinestraImpostazioni.shared.scegliTema(t) }
                        }
                        // fase 5: il cliente sceglie se il tema cambia anche macOS (di serie sì, come prima)
                        RigaInterruttore(T("Cambia anche macOS", "Also switch macOS"),
                                         sotto: T("Scuro o chiaro insieme al tema", "Dark or light along with the theme"),
                                         valore: { temaCambiaMacOS(Impostazioni.object(.temiCambiaMacOS)) }) { Impostazioni.set($0, .temiCambiaMacOS) }
                        // 12/11: il vetro sul pannello della barra e su quello di Claude, spento di serie
                        RigaInterruttore(T("Effetto vetro", "Glass effect"),
                                         sotto: T("Pannelli un po' trasparenti", "Slightly see-through panels"),
                                         valore: { foto ? false : Impostazioni.bool(.vetroPannelli) }) { Impostazioni.set($0, .vetroPannelli) }
                        // 18/11: Prestazioni (Core/Leggera.swift). Basse = le animazioni continue stanno ferme
                        RigaScelta(T("Prestazioni", "Performance"), opzioni: [(id: "basse", titolo: T("Basse", "Low")), (id: "alte", titolo: T("Alte", "High"))],
                                   valore: { Leggera.salvata ? "basse" : "alte" }) { Leggera.salvata = $0 == "basse"; Leggera.cambiata() }
                        // 13/11: il notch Minimal, come nel reel del 12/10
                        RigaScelta(T("Notch", "Notch"), opzioni: [(id: "completo", titolo: T("Completo", "Full")), (id: "minimal", titolo: "Minimal")],
                                   valore: { NotchMinimal.shared.acceso && !foto ? "minimal" : "completo" }) { NotchMinimal.shared.acceso = $0 == "minimal" }
                        // 13/11: il notch che saluta all'avvio (Moduli/Lite/avvio.swift), acceso di serie
                        RigaInterruttore(T("Saluto all'avvio", "Hello on launch"),
                                         sotto: T("Il notch si apre e il razzo decolla", "The notch opens and the rocket takes off"),
                                         valore: { foto ? true : SalutoAvvio.acceso }) { SalutoAvvio.acceso = $0 }
                    }
                    if Self.mostraScrivania(foto: foto) {
                        // 25/10: sfondo e cartelle per chi compra (Moduli/Temi/temi-scrivania.swift), spento di serie
                        GruppoImpostazioni(T("Sfondo e cartelle", "Wallpaper and folders")) {
                            RigaInterruttore(T("Cambia anche sfondo e cartelle", "Change wallpaper and folders too"),
                                             sotto: T("Spento, rimette quelli di prima", "Off puts the old ones back"),
                                             valore: { foto ? false : TemiScrivania.acceso }) { on in
                                if on { TemiScrivania.accendi() } else { TemiScrivania.spegni() }
                            }
                            ForEach(foto ? [] : TemiScrivania.cartelle, id: \.self) { c in
                                RigaTasto((c as NSString).lastPathComponent, sotto: (c as NSString).abbreviatingWithTildeInPath,
                                          tasto: T("Togli", "Remove")) { TemiScrivania.togli(c) }
                            }
                            RigaTasto(T("Cartelle", "Folders"), sotto: T("Solo queste cambiano icona", "Only these change icon"),
                                      tasto: T("Aggiungi…", "Add…")) { TemiScrivania.scegliCartelle() }
                            RigaTasto(T("Cartelle sulla Scrivania", "Folders on the Desktop"),
                                      tasto: T("Aggiungi tutte", "Add all")) { TemiScrivania.aggiungi(TemiScrivania.cartelleSullaScrivania()) }
                        }
                    }
                    GruppoImpostazioni(T("Altri aspetti di Pulsar", "Other Pulsar looks")) {
                        ForEach(AgentMode.allCases.filter { !$0.pieno }, id: \.self) { a in
                            if modo == a {
                                RigaValore(a.title, valore: T("In uso", "In use"))
                            } else {
                                RigaTasto(a.title, tasto: T("Usa", "Use")) { FinestraImpostazioni.shared.agent?.mode = a }
                            }
                        }
                        if modo == .sfondo {
                            RigaScelta(T("Accento", "Accent"), opzioni: [(id: "sistema", titolo: T("Di sistema", "System")), (id: "sfondo", titolo: T("Dallo sfondo", "From wallpaper"))],
                                       valore: { Impostazioni.string(.wallAccent) == "sfondo" ? "sfondo" : "sistema" }) { id in
                                WallpaperTint.shared.useWallAccent = id == "sfondo"
                            }
                        }
                    }
                } }
            }
        }
    }

    /// Il gruppo Sfondo e cartelle è della vendita. Nella build dell'autore li cambia Personale/temi-autore.swift:
    /// lì compare solo nelle foto di vendita, che mostrano la pagina come la vede chi compra.
    private static func mostraScrivania(foto: Bool) -> Bool {
        return true
    }

    /// La riga della pagina bloccata: dice ciò che il tema fa davvero in questa build. Nella build personale sfondo e
    /// cartelle dell'autore (Personale/temi-autore.swift); nella vendita Pulsar, macOS e, se si vuole, sfondo e cartelle.
    private static var rigaBloccata: String {
        T("Dark Matte e White Matte per Pulsar e, se vuoi, anche per macOS, sfondo e cartelle.",
          "Dark Matte and White Matte for Pulsar and, if you want, macOS, wallpaper and folders too.")
    }

    /// Il tema da segnare, come la spunta del menu: quello salvato se Pulsar è in Dark o White Matte, nessuno in Sfondo.
    private static func temaScelto() -> String {
        let modo = GhieraLook.shared.mode
        return modo.pieno ? PulsarTema.attuale.rawValue : ""
    }
}
