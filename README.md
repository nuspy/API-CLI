# API-CLI

Orchestrazione multi-agente per i CLI di AI coding (Claude, Codex, Gemini, Droid), con due interfacce:

- **War Room** (`webapp/`): web app React + Express/WebSocket in cui piu agenti collaborano in una chat condivisa, a round successivi, fino a convergenza (`[PASS]`) o stop manuale. Ogni round crea un git checkpoint nella working directory, con undo dell'ultimo round.
- **PSLLMKit** (modulo PowerShell, v0.3.0): gateway REST verso i CLI tool. Ogni app puo girare come server HTTP indipendente oppure essere invocata direttamente.

La documentazione completa (in italiano) e in [`readme.html`](readme.html).

## Prerequisiti

- Node.js >= 18 (War Room)
- PowerShell >= 7.0 (PSLLMKit)
- Git nel PATH
- Almeno uno dei CLI supportati, gia installato e autenticato: `claude`, `codex` (`OPENAI_API_KEY`), `gemini` (`GEMINI_API_KEY`), `droid`

## War Room

```powershell
cd webapp
npm install
npm run dev      # Vite su http://localhost:5173, backend Express + WS su http://localhost:3001
```

Produzione: `npm run build` poi `npm start` (tutto su http://localhost:3001).

## PSLLMKit

```powershell
Import-Module .\PSLLMKit.psd1
Start-LLMServer -App claude -Port 8081
Get-LLMServerStatus
Invoke-LLMPrompt -App claude -Prompt "Spiega il pattern Observer in 3 righe"
Stop-LLMServer -All
```

Endpoint di ogni server: `POST /api/prompt`, `GET /api/status`, `POST /api/session/reset`, `GET /api/health`.

## TaDaMoo dal terminale

Il modulo porta l'harness TaDaMoo nella riga di comando, senza altri programmi (PowerShell 5.1 o 7; TaDaMoo deve girare, anche su un altro PC):

```powershell
Import-Module .\PSLLMKit.psd1
Enable-TaDaMooPrefix        # Invio manda all'harness le righe che cominciano con il prefisso
```

- `§ fai questo` apre una conversazione nuova nella cartella corrente (la precedente resta, con il suo nome, e si ritrova). `§§ e ora questo` continua la stessa e le manda anche il testo del terminale dall'ultima riga `§`/`§§`.
- Il risultato dell'agente compare sotto la riga, con una barra a sinistra e nel colore scelto (predefinito blu elettrico `#2E7BFF`); le righe degli strumenti sono grigie.
- Se l'agente vuole che la tua shell faccia qualcosa (cd, variabili, ambienti virtuali, ssh), scrive UNA riga sul prompt e aspetta il tuo Invio.
- `tadamoo` (alias di `Invoke-TaDaMoo`) apre una conversazione con un agente nella cartella corrente; `tadamoo "compito"` fa un solo compito.
- Impostazioni in `%APPDATA%\TaDaMoo\terminal.json`: `prefix`, `color`, `server` (predefinito `http://127.0.0.1:7232`), `key`, `mode`. Il livello di permesso lo decide il server: un `mode` più alto di quello impostato in Settings viene rifiutato.

- I comandi della Chat con la barra (`/help`, `/new`, `/model`, `/effort`, `/mode`, `/plan`, `/stop`, `/rename`, `/export`, le skill...) funzionano in `tadamoo` e dopo il prefisso: scrivendo `/` si apre un menu con completamento e scorrimento, e a fianco di ogni comando una breve descrizione nella lingua scelta (`lang` in `terminal.json`).
- Il prompt di `tadamoo` è un piccolo editor: Maiusc+Invio (o barra rovesciata e Invio) va a capo; frecce tra i caratteri, Ctrl+frecce tra le parole, Maiusc+Canc toglie una parola; Su e Giù si muovono tra le righe e poi tra i prompt precedenti (la bozza non si perde).
- Si può scrivere mentre l'agente lavora: la riga arriva all'agente come nella Chat (unita al lavoro, in coda o fatta prima) e il terminale dice cosa è stato deciso. Un server che non risponde per un po' non chiude il terminale: lo dice e riprova.
- Ogni conversazione del terminale ha un nome, dato dal server (un aggettivo e un nome, come `exciting-chair`), resta salvata e compare nell'elenco di Agentic coding insieme alle altre della stessa cartella, che sono raggruppate sotto la cartella. Solo una conversazione in cui non è stato detto niente viene cancellata all'uscita.
- `tadamoo --continue` (o `--continua`, o `-Continue`) riprende l'ultima conversazione usata in questa cartella, anche una aperta da Agentic coding, e mostra la sua storia con gli stessi colori; senza, ne comincia una nuova. `/resume` elenca quelle della cartella (`/resume all`: di tutte), `/resume <numero>` passa a una e ne mostra la storia, `/rename <nome>` la rinomina. Più conversazioni separate possono convivere nella stessa cartella.
- Incollando più righe, ogni a capo diventa una riga nuova nel prompt e non invia: invii tu con un `Enter` (un `Tab` incollato diventa 4 spazi). `Shift+Enter`, o una barra rovesciata prima di `Enter`, vanno a capo anche quando si scrive.
- Le risposte sono disegnate dal server con la libreria `rich` (titoli, elenchi, tabelle, codice con la sintassi) e i passi dell'agente sono colorati per tipo di lavoro.

## Struttura

```
PSLLMKit.psd1 / .psm1   manifest e loader del modulo
Private/                configurazione, server HTTP, esecuzione processi
Public/                 Start/Stop-LLMServer, Get-LLMServerStatus, Invoke-LLMPrompt
Tests/Unit/             test Pester
webapp/src/server/      orchestratore, adapter dei CLI, WebSocket, git checkpoint
webapp/src/client/      frontend React
readme.html             documentazione completa
```

## Licenza

La stessa di TaDaMoo (file `LICENSE`): il modulo ne fa parte. La porta predefinita del server HTTP e 37421.
