// 13/10/2026, l'autore: "rendiamola leggera, non serve che sia stratosferica e piena di animazioni, basta che funzioni per me".
// Con Pulsar leggera (di default) tutte le animazioni continue (TimelineView .animation: meteo, striscia della musica,
// pulsazione del notch, icone a puntini, stella dell'Anima...) restano ferme sul loro fotogramma: si vede tutto, non gira
// niente a 30 fotogrammi al secondo. Le riprese dei reel (isola-demo.swift) la spengono e la rimettono come prima.
import AppKit

//
// 18/11, Pulsar al 45% di CPU: la chiave era spenta sul Mac dell'autore senza che nessuno l'avesse scelto. Le riprese dei
// reel la spegnevano e la rimettevano alla fine; con Pulsar riavviata a metà ripresa (una build) restava spenta per sempre.
// Ora le riprese usano `perRipresa`, che vive solo in memoria: un riavvio torna alla scelta salvata.
// E la scelta ha un interruttore visibile (l'autore: "un pulsante visibile alte performance, basse performance"):
// Impostazioni → Aspetto → Prestazioni, e la tessera in Rapidi. Basse = leggera.
enum Leggera {
    /// La scelta salvata: Basse prestazioni (leggera) di serie.
    static var salvata: Bool {
        get { Impostazioni.object(.pulsarLeggera) as? Bool ?? true }
        set { Impostazioni.set(newValue, .pulsarLeggera) }
    }
    /// Solo per le riprese dei reel, mai salvato: nil = vale la scelta salvata.
    static var perRipresa: Bool? = nil
    static var on: Bool { perRipresa ?? salvata }

    /// Dopo il cambio dal pulsante: le animazioni leggono la scelta quando nascono, quindi Pulsar si riapre da sola
    /// (mezzo secondo) e tutte ripartono con la scelta nuova.
    static func cambiata() {
        let app = Bundle.main.bundlePath.replacingOccurrences(of: "'", with: "'\\''")
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 0.6; /usr/bin/open '\(app)'"]
        try? p.run()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { NSApplication.shared.terminate(nil) }
    }
}
