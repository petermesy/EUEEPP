# EUEE Prep

Flutter Android app for Ethiopian university entrance exam preparation. Product
requirements are documented in
`Ethiopian_Entrance_Exam_Preparation_App_SRS_v1.0 (1).docx`.

## Run locally

```sh
flutter pub get
# Android emulator:
flutter run --dart-define=API_BASE_URL=http://10.0.2.2:3000/api/v1
```

`API_BASE_URL` defaults to the Android emulator's host mapping. Use
`http://localhost:3000/api/v1` for a desktop/web client. For a physical Android
device connected over USB, keep the API running on the development computer and
forward its port before launching the app:

```sh
adb reverse tcp:3000 tcp:3000
flutter run -d <device-serial> \
  --dart-define=API_BASE_URL=http://127.0.0.1:3000/api/v1
```

For a release APK or a device not connected over USB, set `API_BASE_URL` to the
backend URL reachable from that device.

## Admin PDF upload UI

The separate React admin page replaces Telegram's `/upload_textbook` flow for
Grade 9–12 textbook PDFs. It writes the same `TEXTBOOK` records to the study
library; the Telegram exam-question upload remains separate. Start the backend
and apply the database migration first:

```sh
cd backend
npm run prisma:migrate
npm start
```

In another terminal, run the web UI:

```sh
cd admin-ui
npm install
cp .env.example .env
npm run dev
```

Open the Vite URL (`http://localhost:5000`) and sign in with an active
`ADMIN` or `CONTENT_MANAGER` account. Enter the textbook title, choose one of
the supported subjects and Grade 9–12, then choose a PDF up to 100 MB. The
backend validates the textbook metadata and PDF, uploads it to Cloudinary, and
saves a `TEXTBOOK` library record. Cloudinary secrets remain on the backend.
Textbook files are deliberately uploaded with public access so the student app
can fetch their URLs; anyone with a file URL can open it. Cloudinary must allow
public PDF delivery, or its security rules may return HTTP 401.
In production, serve the UI over HTTPS and include its origin in the backend
`CORS_ORIGINS` setting.

To create a local content-manager account for uploads, ensure
`backend/.env` points to your local development database, then run:

```sh
cd backend
npm run seed:content-manager
```

The command refuses production mode and remote database hosts by default. It
asks you to confirm the local seed, then prompts for the phone, display name,
email, and a new password (password input is hidden). It creates or promotes
the account to `CONTENT_MANAGER`; existing accounts keep their existing name
and email. Use a new strong password, not one previously shared in chat.

## Run the API locally

```sh
cd backend
npm install
cp .env.example .env
# Set DATABASE_URL, JWT_ACCESS_SECRET, OTP_HMAC_SECRET, and SMTP settings in .env.
npm run prisma:migrate
npm start
```

Provide long, randomly generated JWT and OTP secrets before starting the API.
SMTP must be configured for registration verification and password recovery;
the API deliberately does not log or return OTP values. Email verification
activates new student accounts. Registration and sign-in stay free whether
payment is enabled or disabled.

## Guest access and freemium settings

Students can explore without registering. The default guest limits are three
AI Tutor questions per day, one sample exercise per day (up to ten questions),
and a preview of one textbook (first five pages). Guest AI and sample-exercise
usage is counted by the API using a hashed installation ID. Guests must create
an account or sign in to sync the question bank. Students can register at any
time; their free account keeps the limited features and supports account-linked
AI chat history. Unpaid accounts can start three practice attempts each day.
The question counter shows the full exam length; only the first 10 questions
per year/subject exam are available, and later navigation slots are locked
until students unlock full access.

An account has one active sign-in session at a time. Signing in on another
device revokes the previous session and signs that device out. This limits
simultaneous account sharing; it does not permanently bind an account to one
physical device or IP address.

An `ADMIN` can change guest access limits and the payment switch in the admin
page; `CONTENT_MANAGER` accounts cannot see or change these settings. Payment
is off by default. When payment is off, registered accounts have full access.
When payment is on, students can still register and sign in; unpaid accounts
retain free access limits, and an approved payment unlocks protected features.
Existing active accounts receive full access when the migration is applied.

Students can upgrade for **200 ETB** by paying the CBE account
`1000351603977` or Telebirr `0974268517`. In the app, they tap the private
`@EUEEPP_bot` link and send a clear payment screenshot. The bot saves the
receipt and sends it to the configured Telegram admins. An admin verifies the
screenshot's transaction reference using the admin bot command
`/verify_payment <receipt-id> <cbe|telebirr> <transaction-reference>`. Verify.et
checks the transaction and its webhook unlocks access when the 200 ETB amount
and receiving account match. Verify.et checks transaction references; it does
not read the screenshot itself. Admins can use `/payment_check <receipt-id>`
to see the latest result. Alternatively, `/approve_payment <receipt-id>`
activates access immediately based on your screenshot review; this manual
approval is final and does not require Verify.et. `/reject_payment` rejects the
receipt. Students can continue using free features while the receipt is under
review.

Textbook previews are enforced by the app's reader, not by a protected file
delivery service. Textbook URLs are public, so a student who obtains a PDF URL
may still retrieve the full file directly.

Before deploying payment or guest-access changes, back up the database, then
apply pending migrations and regenerate the Prisma client:

```sh
cd backend
npx prisma migrate deploy
npx prisma generate
```

Restart the backend service and rebuild/install the Flutter app so students
receive the guest-entry and access-limit experience.

## Deploy the backend on cPanel (Node.js / Passenger)

This deployment method requires a cPanel account whose hosting provider
enables **Setup Node.js App** (Passenger), Node.js **20 or newer**, outbound
HTTPS connections, and PostgreSQL access. Shared hosting may restrict
long-running processes, memory, process count, or outbound database/API
connections; confirm those limits with the provider. The backend does not host
the AI model itself, but calls Gemini over HTTPS.

### 1. Create the cPanel application

1. In cPanel, open **Setup Node.js App** and create an application.
2. Select Node.js 20 or newer and **Production** mode.
3. Set the application root to the uploaded `backend` directory (for example,
   `euee-prep/backend`), choose an application URL such as
   `api.example.com`, and set the startup file to `passenger.js`.
4. Save the application. Use the exact virtual-environment activation command
   shown by cPanel in the following Terminal steps; the path varies by account.

Upload the contents of `backend/` into that application root, including
`passenger.js`, `package.json`, `package-lock.json`, `prisma/`, and `src/`.
Do not upload `node_modules/` or a production `.env` file to a public web
directory. The startup file calls the existing server bootstrap, uses the port
assigned by Passenger, and starts the optional Telegram bot in the same process.

### 2. Configure PostgreSQL and environment variables

Create a PostgreSQL database and user in cPanel or use a managed PostgreSQL
service reachable from the host. This project uses PostgreSQL; a MySQL-only
database is not supported. Give the app's database user access to its database.

In the Node.js application's **Environment Variables** section, add the values
from [`backend/.env.example`](backend/.env.example). At minimum, configure:

- `NODE_ENV=production`
- `DATABASE_URL` with the PostgreSQL connection string supplied by the host
- `JWT_ACCESS_SECRET` and `OTP_HMAC_SECRET` as separate random secrets of at
  least 32 characters
- SMTP settings, so account verification and password recovery email can send
- `GEMINI_API_KEY`, so AI tutoring and question embeddings can work
- `CLOUDINARY_CLOUD_NAME`, `CLOUDINARY_API_KEY`, and
  `CLOUDINARY_API_SECRET` for uploads and question images
- `VERIFY_ET_API_KEY` and `VERIFY_ET_WEBHOOK_SECRET` if admins will use
  `/verify_payment`; keep both on the backend only
- `CORS_ORIGINS` with the exact HTTPS origin(s) of the admin UI, if hosted
  separately

The `PORT` variable is normally assigned by Passenger; do not hardcode a
different port. In production the Express app trusts one proxy hop for
client-IP rate limiting; deploy it only behind cPanel's Passenger/Apache proxy,
not directly on a public port. To enable the Telegram admin bot, also configure
`TELEGRAM_BOT_TOKEN` and `TELEGRAM_ADMIN_IDS` (comma-separated numeric Telegram
user IDs). Leave the token empty to disable it. Run one application process
with the bot enabled: multiple Passenger workers would each start Telegram
long polling and can conflict. If the provider cannot keep the bot process
running reliably, host the bot on a separate always-on service.

Keep all keys and credentials private. Do not paste them into source control,
public files, or chat.

To verify transaction references from the admin bot, create a Verify.et API
key with the `verification:write` permission and register the public HTTPS
webhook URL `https://<your-api-host>/api/v1/webhooks/verify-et` in the Verify.et
dashboard. Set `VERIFY_ET_API_KEY` and `VERIFY_ET_WEBHOOK_SECRET` in the backend
environment, send Verify.et's webhook test, and restart the backend. These
secrets are not required for screenshot submission itself. An admin reads the
transaction reference from the screenshot and runs
`/verify_payment <receipt-id> <cbe|telebirr> <transaction-reference>` in
`@EUEEPP_bot`. Verify.et's signed webhook updates the student's access when the
reference verifies successfully; `/payment_check <receipt-id>` checks status.
The image is delivered only through Telegram and is not uploaded to Verify.et.

To show a branded sender name on verification and password-reset emails, set
`SMTP_FROM` to a display-name address, for example:

```dotenv
SMTP_FROM="EUEE Examination Platform <your-mailbox@gmail.com>"
```

The backend passes this value to Nodemailer as the message sender. Gmail may
still reveal the authenticated mailbox address in message details, and may
replace an unverified sender address. For a branded address on your own domain,
use a mail provider configured for that domain and authenticate its SPF/DKIM
records; a display name does not hide the sender's underlying email address.

### 3. Install dependencies and apply database migrations

In cPanel Terminal, activate the Node.js environment using the command shown
on the application's cPanel page, then change to the application root. For
example, replace both placeholders with the actual values shown by cPanel:

```sh
source /home/CPANEL_USER/nodevenv/euee-prep/backend/20/bin/activate
cd /home/CPANEL_USER/euee-prep/backend
npm install --include=dev
npm run prisma:generate
npm run migrate:deploy
```

`--include=dev` makes the Prisma CLI available for generating the client and
applying migrations, even if the application environment is set to production.
Back up an existing database before applying migrations. Do not use
`prisma migrate dev` against the production database.

### 4. Start and verify the service

For the first start, return to **Setup Node.js App** and click **Start App** or
**Restart** (the exact button depends on the cPanel version). Passenger manages
the Node.js process; do not run `npm start` in a Terminal window to keep it
alive. For later code or environment updates, use the app's **Restart** button,
or run this Passenger restart command from the application root:

```sh
cd /home/CPANEL_USER/euee-prep/backend
mkdir -p tmp
touch tmp/restart.txt
```

Passenger starts the process on the next request after this restart marker is
updated.

Check the app's configured URL in a browser or with curl. If the application
URL is `https://api.example.com`, the checks are:

```sh
curl --fail https://api.example.com/health
curl --fail https://api.example.com/api/v1/guest/access-settings
```

The health endpoint should return `{"status":"ok"}`. If it does not, review the
application's Passenger/error logs in cPanel and verify the configured
environment variables, Node.js version, database access, and migration status.
Restart the app after changing its environment variables or uploading code.

Set the Flutter release build's `API_BASE_URL` to the public API origin plus
`/api/v1`, for example
`https://api.example.com/api/v1`. The admin UI must also be served over HTTPS;
set its origin in `CORS_ORIGINS` and configure its `VITE_API_BASE_URL` to that
same API URL before building the UI.

## Telegram admin bot

The optional Telegram bot supports payment receipt review, legacy verified
student approvals, and adding textbooks/question papers without a separate dashboard. Create a bot with
BotFather and get your numeric Telegram user ID (for example, from
`@userinfobot`), then add these settings to `backend/.env`:

```dotenv
TELEGRAM_BOT_TOKEN=your-bot-token
TELEGRAM_ADMIN_IDS=your-numeric-telegram-user-id
TELEGRAM_BOT_USERNAME=EUEEPP_bot
TELEGRAM_API_BASE_URL=https://api.telegram.org
CLOUDINARY_CONTENT_FOLDER=euee-prep
```

The bot reuses the configured `CLOUDINARY_CLOUD_NAME`, `CLOUDINARY_API_KEY`,
and `CLOUDINARY_API_SECRET`. Keep the bot token and Cloudinary secret private.
Only the configured Telegram IDs in private chats can use the bot. Start the
backend with `npm start`; the bot uses long polling, so no public webhook is
needed.

Available commands:

- `/payment_status` shows whether payment is currently required.
- `/payment_on` enables paid access for protected features; registration and sign-in remain free.
- `/payment_off` gives registered students full platform access.
- `/pending_payments` lists up to ten payment receipts waiting for review.
- New payment screenshots are sent directly to configured admin chats.
- `/view_payment <receipt-id>` retrieves a submitted screenshot again.
- `/verify_payment <receipt-id> <cbe|telebirr> <transaction-reference>` asks Verify.et to check the transaction reference from the screenshot.
- `/payment_check <receipt-id>` checks the latest Verify.et/payment status.
- `/approve_payment <receipt-id>` approves the receipt and unlocks full access.
- `/reject_payment <receipt-id>` rejects the receipt so the student can resubmit.
- `/pending` and `/approve <user-id>` support legacy admin-approval accounts.
- `/upload_textbook` uploads a Grade 9–12 textbook PDF for Biology, Chemistry,
  English, Mathematics, or Physics.
- `/upload_questions` uploads a question paper PDF or UTF-8 `.txt` file.
- `/cancel` cancels an upload in progress.

For textbooks, send `Title | Subject | Grade | -`, then attach the PDF.
Textbook subjects must be Biology, Chemistry, English, Mathematics, or Physics;
grades must be 9–12. For question papers, send `Title | Subject | Grade | Year`
(use `-` if no year applies), then attach the document. The Telegram-hosted Bot
The Telegram-hosted Bot API only allows bots to download files up to 20 MB. To
allow files up to 100 MB on Ubuntu, build Telegram's official Bot API server:

```sh
sudo apt update
sudo apt install -y git cmake g++ gperf zlib1g-dev libssl-dev
git clone --recursive https://github.com/tdlib/telegram-bot-api.git
cd telegram-bot-api
mkdir build && cd build
cmake -DCMAKE_BUILD_TYPE=Release ..
cmake --build . --target telegram-bot-api -j"$(nproc)"
sudo cmake --install .
```

Create an application at `my.telegram.org` to obtain `api_id` and `api_hash`.
Stop the existing backend, call Telegram's `logOut` method once for the bot,
then start the local server (keep these credentials private):

```sh
export TELEGRAM_API_ID='your-api-id'
export TELEGRAM_API_HASH='your-api-hash'
mkdir -p "$HOME/telegram-bot-api-data"
telegram-bot-api --local --http-port=8081 --dir="$HOME/telegram-bot-api-data"
```

Set these in `backend/.env`, using the actual absolute directory path:

```dotenv
TELEGRAM_API_BASE_URL=http://127.0.0.1:8081
TELEGRAM_API_FILES_DIR=/home/your-linux-user/telegram-bot-api-data
```

The backend must be able to read that same directory. If the services run in
separate containers, mount it at the same path in both containers and use the
Bot API container's service name instead of `127.0.0.1`. Restart the backend
after setting these values. Cloudinary must also allow uploads up to 100 MB.
Published textbooks appear in the app's Library, where students can filter by
grade and subject, search the catalog, and read PDFs in the app. Students can
download a textbook for offline reading; saved books remain in the Library
across app restarts. While online, students can select text in a textbook and
ask the AI Tutor for an explanation. AI explanations require an internet
connection. If a PDF has no readable text layer or contains broken character
mapping, the reader reports that the selection cannot be used; replace that PDF
with a searchable copy or OCR it before upload.
Apply the Prisma migration before starting with the bot enabled:

```sh
cd backend
npx prisma generate
npx prisma migrate deploy
npm start
```

The app includes sign-in, student registration, email verification, password
recovery, and a student home with library and practice sections. Practice
supports keyword search over imported exam questions, with subject and year
filters.

## Import and search exam questions

The JSONL importer defaults to the repository's `RAG/jsonl_questions/` folder
and performs a dry run first:

```sh
cd backend
npm run questions:import
```

Check the report for skipped questions, missing answer keys, and image-based
questions. To create database records after applying migrations, explicitly
run:

```sh
npx prisma migrate deploy
npm run questions:import -- --apply
```

The importer never changes the source JSONL files and matches records by source
file/question ID. Since this question bank has already been reviewed, imported
records are marked `PUBLISHED` unless the source explicitly flags them for
manual review, and any answer key or explanation present in the source is
marked verified. Re-running the importer updates changed question content and
metadata, clears stale embeddings when searchable content changes, and
reconciles linked images when their count or metadata changes. Unchanged
records and image links are left alone. When source image bytes change without
a metadata change, select the affected subject and force its image links to be
refreshed:

```sh
npm run questions:import -- --apply --subject=Physics --refresh-images
```

`--subject` is case-insensitive; omit it to import the full bank.
`--refresh-images` reuploads images for the selected records and replaces their
existing links. Redundant page-crop images are skipped when the question is
fully extractable as text; equations, formulas, graphs, diagrams, data tables,
and other visual-dependent questions retain their images. The Physics question
bank has been curated to remove full-page images
from text-only questions while retaining formula and diagram images. It decodes
supported base64 PNG, JPEG, and WebP images, validates their file signatures,
uploads them to Cloudinary, and saves only Cloudinary URLs and image metadata in
PostgreSQL. A visual tagged `complete-question` takes precedence over legacy
question crops and per-choice images, so the app imports and displays exactly
one image containing the question and its choices. For older records without
that marker, `choice_visuals` integer entries are treated as zero-based
references into `visuals`, and all retained visuals are displayed. Each image
is limited to 8 MB. The dry run reports image counts and bytes without
uploading anything. It infers year from the filename first (then its folder)
and subject from the filename. Question text, options, year, page and
source-file metadata are searchable. Grade/topic are left unset
because the current JSONL records do not supply them.

The authenticated endpoint `POST /api/v1/questions/search` performs PostgreSQL
full-text keyword retrieval and accepts `query`, plus optional `subject`,
`year`, `grade`, `topic`, and `limit` filters. The app also downloads the
published question bank from the paginated `GET /api/v1/questions/library`
endpoint. It stores questions and verified answers in SQLite and downloads
question images to local app storage. Guests must sign up or sign in before
syncing. Signed-in unpaid accounts sync the full bank but can practise only
the first 10 questions from each year/subject exam; the remaining navigation
slots are locked and prompt them to unlock access. Unpaid accounts can start
three practice attempts per day. The app refreshes the cache every 24 hours and
provides a manual sync button. Previously downloaded full-bank data cannot be
remotely erased from a device, so local access controls are not tamper-proof DRM.

Students can start an offline quiz by selecting an exam year and subject from
the downloaded question bank. Full-access accounts can access every published
question; unpaid accounts can answer only the first 10. The full paper length
and locked navigation slots are shown, and tapping a locked slot prompts the
student to unlock access. The available questions are snapshotted locally for
the session. Before
starting, students choose Practice mode (immediate feedback)
or Examination mode (answers and explanations remain hidden until submission).
Both modes show one question at a time, support question navigation, and save
progress in SQLite. Practice mode reveals the answer and explanation as each
question is answered.

Examination mode uses configurable per-year, per-subject durations. Defaults
are English and Aptitude: 2 hours; Mathematics: 3 hours; Physics: 2 hours
30 minutes; Chemistry and Biology: 2 hours 30 minutes. The deadline is based
on the saved start time, so leaving and resuming does not reset the timer.
Exams submit locally when time expires. Results include correct, incorrect,
unanswered, and unscored counts, percentage, and question-by-question answer
and explanation review. Questions without a verified answer key are retained
in the paper and reported as unscored; percentage is calculated over scorable
questions only. SQLite stores each attempt and calculates scores without
negative marking. Student attempts and scores remain on that phone and are
never sent to the backend.

## Semantic AI question answering (online)

The optional `POST /api/v1/questions/ask` endpoint uses Gemini for retrieval
embeddings and response generation. It combines cosine-similarity semantic
retrieval with PostgreSQL full-text results and cites reviewed question-bank
sources when they are relevant. When no question-bank match exists, it uses
general subject knowledge to explain the question or textbook passage without
inventing citations. Requests are authenticated and limited to 10 per minute
per user; each question or passage can contain up to 4,000 characters. AI
answers require internet access; SQLite keyword search, quizzes, and scoring
continue to work offline.

The **AI Tutor** tab provides a separate chatbot-style dashboard. Conversations
and messages are saved locally in SQLite and scoped to the signed-in student's
account. AI replies use the authenticated question-answering API;
the original student message is retained locally if the request fails. Chat
history is not uploaded automatically. Students can press **Sync** to upload
local history and download history for the same account on another device.

To enable cloud history sync, apply the chat migration and restart the API:

```sh
cd backend
npx prisma migrate deploy
npm start
```

The sync endpoint derives account ownership from the authenticated access
token; client-supplied user IDs are not used to select the server-side owner. The Gemini key remains on the backend and is never shipped to Flutter.

Add these settings to `backend/.env`:

```dotenv
GEMINI_API_KEY=your-google-ai-studio-api-key
GEMINI_EMBEDDING_MODEL=gemini-embedding-001
GEMINI_GENERATION_MODEL=gemini-2.5-flash
```

After the question bank is imported and published, generate embeddings:

```sh
cd backend
npx prisma migrate deploy
npm run questions:embed
npm run questions:embed -- --apply
```

Apply the Prisma migrations after setting `GEMINI_API_KEY`. The first
`questions:embed` command reports how many questions need embeddings without
calling Gemini. `--apply` creates 768-dimensional retrieval embeddings in
PostgreSQL using batches of 25; it may incur Gemini API usage. If the JSONL
bank has not yet been imported, run `npm run questions:import -- --apply`
before generating embeddings. The embedding command skips already embedded
questions and can be rerun after a quota limit; it throttles batches and retries
transient Gemini rate limits. Restart the backend after embedding, then use the
**AI Tutor** tab. Empty semantic-index results are not cached, so a newly
populated index becomes available on the next request after restart. A
non-empty semantic index is cached for up to five minutes. The app shows
citations and labels generated content as AI study help, not an official answer
key. When importing additional questions, rerun the embedding command.

The backend can use an OpenAI-compatible chat-completion provider for answer
generation. `LLM_PROVIDER`, `LLM_BASE_URL`, `LLM_MODEL`, and `LLM_API_KEY` in
`RAG/postgres_pgvector/.env` are loaded as fallback settings when not already
set in the backend process. Groq chat models generate the tutor response; they
do not replace the Gemini embedding model. When Gemini is unavailable or
rate-limited, the tutor falls back to keyword retrieval and still generates a
grounded answer with the configured chat model. Restart the backend after
changing provider settings.

Unsupported, invalid, or oversized image data is reported by the importer and
marked as unavailable. Embeddings include question text, instructions, passages,
and options; they do not include image pixels.

Authentication uses the SRS contract: `/auth/register`, `/auth/verify-email`,
`/auth/resend-email-otp`, `/auth/login`, `/auth/refresh`, `/auth/logout`,
`/auth/forgot-password`, `/auth/verify-reset-otp`, `/auth/reset-password`, and
`/auth/me`. Credentials and session tokens are stored with
`flutter_secure_storage`; no test account or fake production fallback is used.
The API authentication endpoints, admin bot, and PostgreSQL migrations are in
`backend/`.

## Architecture

The app follows the Flutter/Dart, BLoC, and Dio direction in the SRS. All
application and backend code belongs in this repository.
