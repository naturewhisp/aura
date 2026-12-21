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

## Avvisi di Android

A.U.R.A. non è sul Play Store, quindi Android può mostrare un avviso. Google sta introducendo la registrazione obbligatoria degli
sviluppatori anche per le app installate a mano: dal 30 settembre 2026 in Brasile, Indonesia, Singapore e Thailandia, dal 2027 nel resto
del mondo. Riguarda i dettagli di chi distribuisce: vedi la [guida al rilascio](RELEASE_PROCESS.md#12-apk-android).

## Privacy

Le partite restano sul telefono. Con Gemini Nano il componente di Google invia a Google dati tecnici sull'uso ma, secondo Google, non
i testi. I dettagli sono nell'app, in «Privacy e licenze».
