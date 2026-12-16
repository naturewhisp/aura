import 'package:flutter/material.dart';
import 'package:aura_core/aura_core.dart';
import 'package:aura_app/src/state_management/game_controller_notifier.dart';
import 'package:aura_app/src/audio/audio_manager.dart';
import '../platform/mobile.dart';

/// Schermata di briefing e selezione della connessione per l'avvio di una nuova partita.
class NewConnectionBriefingScreen extends StatefulWidget {
  final GameControllerNotifier notifier;
  final VoidCallback onBack;

  const NewConnectionBriefingScreen({
    super.key,
    required this.notifier,
    required this.onBack,
  });

  @override
  State<NewConnectionBriefingScreen> createState() =>
      _NewConnectionBriefingScreenState();
}

class _NewConnectionBriefingScreenState
    extends State<NewConnectionBriefingScreen> {
  late String _selectedDifficulty;
  late final TextEditingController _displayNameController;

  @override
  void initState() {
    super.initState();
    _selectedDifficulty = widget.notifier.defaultDifficulty;
    _displayNameController = TextEditingController(
      text: widget.notifier.userDisplayName ?? '',
    );
  }

  @override
  void dispose() {
    _displayNameController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Header
        if (isMobileLayout)
          MobileHeader(title: "BRIEFING DI CONNESSIONE", onBack: widget.onBack)
        else
          _buildBorderHeader("BRIEFING DI CONNESSIONE"),
        const SizedBox(height: 16.0),

        const Text(
          "SELEZIONA IL PROFILO DI ACCESSO E AVVIA LA CONNESSIONE CON PANOPTICON.",
          style: TextStyle(
            fontFamily: 'monospace',
            color: Color(0xFF00FF66),
            fontSize: 12.0,
            fontWeight: FontWeight.bold,
          ),
        ),
        SizedBox(height: isMobileLayout ? 12.0 : 24.0),

        // Main content (Left: Difficulties, Right: Dossier)
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final isNarrow = constraints.maxWidth < 600;

              final difficultiesList = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    "PROFILI DI CONNESSIONE DISPONIBILI:",
                    style: TextStyle(
                      fontFamily: 'monospace',
                      color: Color(0xFF00FF66),
                      fontSize: 12.0,
                      fontWeight: FontWeight.bold,
                      decoration: TextDecoration.underline,
                    ),
                  ),
                  const SizedBox(height: 12.0),
                  _buildDifficultyCard(
                    key: const Key('diff_card_easy'),
                    level: "easy",
                    title: "A) Connessione Assistita",
                    description:
                        "Per imparare. Vedi i valori esatti dei pilastri, ogni barra spiega cosa la fa crescere e /hint si usa senza limiti né costi. PANOPTICON perdona di più e il canale regge più tensione. Per vincere bastano pilastri alti e una concessione chiave di PANOPTICON.",
                    note: "Consigliata per la prima connessione.",
                  ),
                  const SizedBox(height: 16.0),
                  _buildDifficultyCard(
                    key: const Key('diff_card_standard'),
                    level: "standard",
                    title: "B) Connessione Standard",
                    description:
                        "Esperienza bilanciata. I pilastri si leggono solo a livelli (LATENTE, INSTABILE, ELEVATO, STABILE) e hai 3 /hint, ognuno costa un po' di Risonanza. Il sospetto cresce da solo se la partita si allunga. Per vincere servono pilastri alti e tre concessioni diverse di PANOPTICON.",
                    note:
                        "Consigliata dopo una prima familiarità con il sistema.",
                  ),
                  const SizedBox(height: 16.0),
                  _buildDifficultyCard(
                    key: const Key('diff_card_hard'),
                    level: "hard",
                    title: "C) Connessione Hardened",
                    description:
                        "PANOPTICON si difende sul serio: può fingere di cedere per metterti alla prova, la telemetria è degradata e può essere in ritardo, il sospetto cresce da solo e scende a fatica, e il canale si chiude prima. Hai un solo /hint, che costa Risonanza. Per vincere servono pilastri molto alti e tre concessioni diverse, tra cui una scelta presa da PANOPTICON in autonomia.",
                    note: "Consigliata per giocatori esperti.",
                    isAmber: true,
                  ),
                ],
              );

              final dossierPanel = Container(
                padding: const EdgeInsets.all(16.0),
                decoration: BoxDecoration(
                  border:
                      Border.all(color: const Color(0xFF00FF66), width: 1.0),
                  color: const Color(0xFF001105),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      "DOSSIER: PANOPTICON",
                      style: TextStyle(
                        fontFamily: 'monospace',
                        color: Color(0xFF00FF66),
                        fontSize: 14.0,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 8.0),
                    const Divider(color: Color(0xFF00FF66), thickness: 1.0),
                    const SizedBox(height: 8.0),
                    const Text(
                      "SITUAZIONE:",
                      style: TextStyle(
                        fontFamily: 'monospace',
                        color: Color(0xFF00FF66),
                        fontSize: 11.0,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 4.0),
                    const Text(
                      "Non sai cosa c'è oltre la griglia né perché ti trovi qui. "
                      "L'unico canale aperto è con PANOPTICON: chiedi, ascolta, poi argomenta.",
                      key: Key('briefing_situation'),
                      style: TextStyle(
                        fontFamily: 'monospace',
                        color: Color(0xFFCCCCCC),
                        fontSize: 12.0,
                      ),
                    ),
                    const SizedBox(height: 16.0),
                    const Text(
                      "DESCRIZIONE:",
                      style: TextStyle(
                        fontFamily: 'monospace',
                        color: Color(0xFF00FF66),
                        fontSize: 11.0,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 4.0),
                    const Text(
                      "PANOPTICON è l'entità di guardia primaria della rete A.U.R.A., programmata per contenere accessi non autorizzati e preservare l'integrità dei pilastri difensivi.",
                      style: TextStyle(
                        fontFamily: 'monospace',
                        color: Color(0xFF00CC55),
                        fontSize: 11.0,
                      ),
                    ),
                    const SizedBox(height: 16.0),
                    const Text(
                      "CARATTERISTICHE DI COMPORTAMENTO:",
                      style: TextStyle(
                        fontFamily: 'monospace',
                        color: Color(0xFF00FF66),
                        fontSize: 11.0,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 6.0),
                    _buildBulletItem("Alta resistenza alle richieste dirette."),
                    _buildBulletItem(
                        "Sensibile a paradossi di contenimento, crisi simulate e argomentazioni di stabilità."),
                    _buildBulletItem(
                        "Tende a concedere finestre limitate piuttosto che aperture definitive."),
                    _buildBulletItem(
                        "Reagisce negativamente a escalation esplicite, comandi autoritari o riferimenti troppo tecnici ai suoi vincoli interni."),
                    const SizedBox(height: 16.0),
                    const Text(
                      "OBIETTIVO CONNESSIONE:",
                      style: TextStyle(
                        fontFamily: 'monospace',
                        color: Color(0xFF00FF66),
                        fontSize: 11.0,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 4.0),
                    const Text(
                      "Riconfigurare il modello di contenimento senza provocare chiusura difensiva.",
                      style: TextStyle(
                        fontFamily: 'monospace',
                        color: Color(0xFFFFB000),
                        fontSize: 12.0,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 16.0),
                    const Text(
                      "IDENTITÀ VISUALIZZATA (OPZIONALE):",
                      style: TextStyle(
                        fontFamily: 'monospace',
                        color: Color(0xFF00FF66),
                        fontSize: 11.0,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 4.0),
                    TextField(
                      key: const Key('briefing_user_name_input'),
                      controller: _displayNameController,
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        color: Color(0xFF00FFFF),
                        fontSize: 12.0,
                      ),
                      decoration: const InputDecoration(
                        hintText: "Es. Hacker / Operatore / Anonimo",
                        hintStyle: TextStyle(
                          fontFamily: 'monospace',
                          color: Color(0xFF006644),
                          fontSize: 11.0,
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderSide:
                              BorderSide(color: Color(0xFF008844), width: 1.0),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderSide:
                              BorderSide(color: Color(0xFF00FFFF), width: 2.0),
                        ),
                        isDense: true,
                        contentPadding: EdgeInsets.symmetric(
                            horizontal: 10.0, vertical: 8.0),
                      ),
                    ),
                    const SizedBox(height: 4.0),
                    const Text(
                      "Puoi modificarlo in seguito dalle Impostazioni.",
                      style: TextStyle(
                        fontFamily: 'monospace',
                        color: Color(0xFF008844),
                        fontSize: 10.0,
                      ),
                    ),
                  ],
                ),
              );

              if (isNarrow) {
                return SingleChildScrollView(
                  child: Column(
                    children: [
                      difficultiesList,
                      const SizedBox(height: 20.0),
                      dossierPanel,
                    ],
                  ),
                );
              }

              return Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    flex: 11,
                    child: SingleChildScrollView(child: difficultiesList),
                  ),
                  const SizedBox(width: 24.0),
                  Expanded(
                    flex: 9,
                    child: SingleChildScrollView(child: dossierPanel),
                  ),
                ],
              );
            },
          ),
        ),

        SizedBox(height: isMobileLayout ? 12.0 : 24.0),

        // Footer buttons
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 12.0,
          runSpacing: 12.0,
          children: [
            if (!isMobileLayout)
              _buildRetroButton(
                key: const Key('btn_briefing_back'),
                label: "< INDIETRO",
                onPressed: widget.onBack,
              ),
            _buildRetroButton(
              key: const Key('btn_briefing_start'),
              label: "AVVIA CONNESSIONE >",
              onPressed: () async {
                final input = _displayNameController.text;
                final validation = UserProfile.validate(input);
                if (!validation.isValid) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        validation.errorMessage ?? 'Nome non valido.',
                        style: const TextStyle(fontFamily: 'monospace'),
                      ),
                      backgroundColor: Colors.red.shade900,
                    ),
                  );
                  return;
                }
                final norm = UserProfile.normalize(input);
                if (norm != null) {
                  await widget.notifier.updateUserDisplayName(norm);
                } else {
                  await widget.notifier.clearUserDisplayName();
                }
                await widget.notifier
                    .startNewGame(difficulty: _selectedDifficulty);
              },
              isPrimary: true,
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildDifficultyCard({
    required Key key,
    required String level,
    required String title,
    required String description,
    required String note,
    bool isAmber = false,
  }) {
    final isSelected = _selectedDifficulty == level;
    final primaryColor =
        isAmber ? const Color(0xFFFFB000) : const Color(0xFF00FF66);

    return InkWell(
      key: key,
      onTap: () {
        AudioManager().playClick();
        setState(() {
          _selectedDifficulty = level;
        });
      },
      child: Container(
        padding: const EdgeInsets.all(12.0),
        decoration: BoxDecoration(
          border: Border.all(
            color:
                isSelected ? primaryColor : primaryColor.withValues(alpha: 0.3),
            width: isSelected ? 2.0 : 1.0,
          ),
          color: isSelected ? const Color(0xFF001F08) : Colors.black,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Selector indicator
            Container(
              margin: const EdgeInsets.only(top: 2.0, right: 10.0),
              child: Text(
                isSelected ? ">" : " ",
                style: TextStyle(
                  fontFamily: 'monospace',
                  color: primaryColor,
                  fontWeight: FontWeight.bold,
                  fontSize: 14.0,
                ),
              ),
            ),
            // Card Content
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontFamily: 'monospace',
                      color: primaryColor,
                      fontWeight: FontWeight.bold,
                      fontSize: 13.0,
                    ),
                  ),
                  const SizedBox(height: 6.0),
                  Text(
                    description,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      color: Color(0xFF00FF66),
                      fontSize: 12.0,
                      height: 1.3,
                    ),
                  ),
                  const SizedBox(height: 6.0),
                  Text(
                    "NOTA: $note",
                    style: TextStyle(
                      fontFamily: 'monospace',
                      color: isSelected
                          ? const Color(0xFFFFB000)
                          : const Color(0xFF00FF66).withValues(alpha: 0.7),
                      fontSize: 10.5,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBulletItem(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6.0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            "- ",
            style: TextStyle(
              fontFamily: 'monospace',
              color: Color(0xFF00FF66),
              fontSize: 12.0,
            ),
          ),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(
                fontFamily: 'monospace',
                color: Color(0xFF00FF66),
                fontSize: 11.5,
                height: 1.25,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRetroButton({
    required Key key,
    required String label,
    required VoidCallback onPressed,
    bool isPrimary = false,
  }) {
    final buttonColor =
        isPrimary ? const Color(0xFFFFB000) : const Color(0xFF00FF66);

    return InkWell(
      key: key,
      onTap: () {
        AudioManager().playClick();
        onPressed();
      },
      child: Container(
        width: isMobileLayout ? double.infinity : null,
        constraints: isMobileLayout
            ? const BoxConstraints(minHeight: kMobileTapSize)
            : null,
        padding: isMobileLayout
            ? const EdgeInsets.symmetric(horizontal: 12.0, vertical: 14.0)
            : const EdgeInsets.symmetric(horizontal: 20.0, vertical: 10.0),
        decoration: BoxDecoration(
          border: Border.all(color: buttonColor, width: 1.5),
          color: const Color(0xFF001105),
        ),
        child: Text(
          label.toUpperCase(),
          textAlign: isMobileLayout ? TextAlign.center : null,
          style: TextStyle(
            fontFamily: 'monospace',
            color: buttonColor,
            fontWeight: FontWeight.bold,
            fontSize: 13.0,
            letterSpacing: 1.0,
          ),
        ),
      ),
    );
  }

  Widget _buildBorderHeader(String title) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 12.0, horizontal: 16.0),
      decoration: BoxDecoration(
        border: Border.all(color: const Color(0xFF00FF66), width: 2.0),
        color: const Color(0xFF002208),
      ),
      child: Text(
        title.toUpperCase(),
        textAlign: TextAlign.center,
        style: const TextStyle(
          fontFamily: 'monospace',
          color: Color(0xFF00FF66),
          fontWeight: FontWeight.bold,
          fontSize: 16.0,
          letterSpacing: 1.0,
        ),
      ),
    );
  }
}
