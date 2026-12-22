# A.U.R.A. su Android: installazione

## Cosa serve

- Avere almeno 18 anni: lo chiedono le condizioni di Google per Gemini Nano. L'app lo fa confermare al primo avvio.
- Android 14 o successivo, processore arm64.
- Per la modalità consigliata: GPU adatta a Gemma 4 E4B, 6 GB liberi e un file di 3,5 GB da scaricare dall'app.
- Per la modalità veloce: un telefono con Gemini Nano. Nessun file da scaricare.

L'unico telefono provato è il Pixel 10 Pro con 16 GB di memoria. A.U.R.A. all'avvio controlla il telefono e dice che cosa manca.

## Installare

1. Dalla [pagina delle versioni](https://github.com/naturewhisp/aura/releases) scarica `aura-v<versione>-android-arm64.apk`.
2. Aprilo e, se Android lo chiede, consenti al browser di installare app. Puoi togliere il permesso subito dopo.
3. Apri A.U.R.A. e segui la configurazione. La voce è facoltativa: si scarica dalle impostazioni (326 MB).

Per controllare il file scaricato, confronta il suo SHA-256 con quello in `AURA-<versione>-SHA256SUMS.txt`.

## Aggiornare

Installa il nuovo APK sopra quello vecchio: partite e modelli restano. Disinstallare l'app cancella invece tutto, modelli compresi.

Chi ha una build di sviluppo deve disinstallarla prima: ha una firma diversa e Android rifiuta l'aggiornamento.

Se nelle impostazioni è acceso «Controlla aggiornamenti», una volta al giorno A.U.R.A. chiede a GitHub se c'è una versione nuova e, in caso, mostra una riga nel menu con il link alla pagina. L'[ultima versione ufficiale](https://github.com/naturewhisp/aura/releases/latest) è sempre raggiungibile dalle impostazioni.

### Aggiornamento automatico

Solo per chi ha una versione ufficiale: sulle versioni di prova l'opzione è disattivata. All'inizio è spenta.

1. Nel menu apri «Configura canale» e, nella sezione «Aggiornamenti», accendi «Installa automaticamente». «Controlla aggiornamenti» deve
   essere acceso.
2. Se manca il permesso, A.U.R.A. spiega a che cosa serve. Tocca «Apri impostazioni», scegli «Consenti sempre» (su altre versioni di Android
   attiva l'interruttore) e torna indietro. Con «Non ora» l'opzione resta com'era.

Da quel momento A.U.R.A. scarica la versione ufficiale nuova (circa 230 MB) solo con una rete non a consumo, di solito il Wi-Fi, e la
controlla con l'elenco firmato. L'installazione parte solo dal menu principale, mai durante una partita, dopo un conto di 10 secondi:
«Più tardi» la rimanda al prossimo avvio, «Installa ora» la fa partire subito.

Se stai scaricando o importando un modello o la voce, l'aggiornamento aspetta: nel menu leggi «In attesa del modello» e alla fine il conto
riparte da 10. Serve anche spazio libero, circa 1 GB: se manca, il menu dice quanto liberarne e A.U.R.A. riprova al prossimo avvio, oppure
subito con «Riprova».

**L'app si chiude** mentre Android la aggiorna. Sul Pixel 10 Pro con Android 17 si riapre da sola; se non succede, riaprila tu o, se hai
consentito le notifiche, tocca «A.U.R.A. è stata aggiornata». Partite, impostazioni e modelli restano.

Android può chiedere comunque una conferma: sempre se manca il permesso, a volte se due aggiornamenti sono molto vicini.
Questo comportamento è stato provato solo su Android 17.

- **Se rifiuti**, A.U.R.A. non riprova da sola con quella versione. Nel menu restano «Riprova» e «Apri pagina»; la versione successiva
  verrà proposta normalmente.
- **Se esci dalla finestra di Android senza rispondere**, «Riprendi» nel menu la riapre.

**Per disattivarlo** spegni «Installa automaticamente»: il download si ferma e il file scaricato si elimina. Il permesso si toglie nelle
impostazioni di Android, tra gli accessi speciali delle app, alla voce per installare app sconosciute (il nome cambia da telefono a
telefono). Se togli solo il permesso, Android chiederà conferma a ogni aggiornamento.

## Avvisi di Android

A.U.R.A. non è sul Play Store, quindi Android può mostrare un avviso. Google sta introducendo la registrazione obbligatoria degli
sviluppatori anche per le app installate a mano: dal 30 settembre 2026 in Brasile, Indonesia, Singapore e Thailandia, dal 2027 nel resto
del mondo. Riguarda i dettagli di chi distribuisce: vedi la [guida al rilascio](RELEASE_PROCESS.md#12-apk-android).

## Privacy

Le partite restano sul telefono. Con Gemini Nano il componente di Google invia a Google dati tecnici sull'uso ma, secondo Google, non
i testi. I dettagli sono nell'app, in «Privacy e licenze».
