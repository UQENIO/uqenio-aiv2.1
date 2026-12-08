# UQENIO AI – wersja 2.1.0

Klient Flutter dla własnego serwera AI. Projekt zachowuje kontrakt API przyjęty w wersji 2.0 i dodaje obsługę ponawiania odpowiedzi, walidację tokenu przy ponownym łączeniu, timeouty pobierania odpowiedzi, obsługę URL/Base64 obrazów oraz podgląd zasobów, jeśli backend zwraca ich zawartość.

## Wymagania

- Flutter stable z Dart 3.3 lub nowszym.
- Android Studio i Android SDK.
- Działający backend zgodny z kontraktem poniżej.
- Backend musi udostępniać HTTPS (HTTP jest celowo wyłączone w Android Manifest).

## Pierwsze uruchomienie

W katalogu `uqenio_ai` wykonaj:

```bash
flutter create . --platforms=android
flutter pub get
flutter analyze
flutter test
flutter run
```

Polecenie `flutter create` uzupełnia pliki platformowe i Gradle Wrapper zależne od zainstalowanej wersji Flutter. Zachowaj `applicationId`/namespace `com.uqenio.ai` w wygenerowanym `android/app/build.gradle(.kts)` i sprawdź, czy manifest zachował uprawnienie INTERNET oraz `usesCleartextTraffic=false`.

APK release:

```bash
flutter build apk --release
```

## Referencyjny backend (opcjonalny, jeśli nie masz własnego)

W katalogu `server/` znajduje się prosty serwer FastAPI zgodny z endpointami klienta. Do uruchomienia lokalnie:

```bash
cd server
python -m venv .venv
# Windows: .venv\Scripts\activate
# Linux/macOS: source .venv/bin/activate
pip install -r requirements.txt
cp .env.example .env
# Ustaw OPENAI_API_KEY w środowisku lub uruchomieniu procesu
uvicorn main:app --host 0.0.0.0 --port 8000
```

W produkcji wystaw serwer wyłącznie przez HTTPS (reverse proxy), ustaw trwały wolumen dla SQLite i sekret `OPENAI_API_KEY` w menedżerze sekretów. Nie umieszczaj klucza dostawcy AI w aplikacji mobilnej. Referencyjny endpoint rejestracji jest otwarty i przeznaczony do testów: przed publicznym wdrożeniem dodaj rate limiting, ochronę przed automatycznym zakładaniem urządzeń, monitoring oraz politykę kopii zapasowych. PDF-y skanowane bez warstwy tekstowej wymagają OCR; referencyjny serwer zwraca dla nich błąd 422 zamiast zgadywać treść.

## Konfiguracja serwera

W ekranie startowym wpisz pełny adres HTTPS, np. `https://ai.twojadomena.pl`. Aplikacja sprawdza `GET /health`, sprawdza istniejący token przez `GET /v1/conversations`, a jeśli token jest nieważny lub pochodzi z innego adresu, rejestruje urządzenie przez `POST /v1/register`.

## Kontrakt API

Wszystkie endpointy `/v1` poza rejestracją wymagają `Authorization: Bearer <token>`. JSON powinien być kodowany UTF-8.

| Metoda | Endpoint | Oczekiwana odpowiedź / dane |
|---|---|---|
| GET | `/health` | JSON, opcjonalnie `ai_configured: true` |
| POST | `/v1/register` | `{ "install_id": "..." }` → `{ "token": "..." }` |
| GET | `/v1/conversations` | `{ "items": [...] }` lub `{ "conversations": [...] }` |
| POST | `/v1/conversations` | `{ "title": "..." }` → `{ "id": "..." }` |
| GET | `/v1/conversations/{id}/messages` | `{ "items": [...] }` lub `{ "messages": [...] }` |
| POST | `/v1/conversations/{id}/messages` | `{ "role": "user/assistant", "content": "..." }` |
| DELETE | `/v1/conversations/{id}` | status 2xx |
| POST | `/v1/chat` | `{ "message": "...", "conversation_id": "...", "history": [...] }` → `{ "answer": "..." }` |
| POST | `/v1/images/generate` | `{ "prompt": "...", "size": "1024x1024" }` → `{ "b64_json": "..." }` lub `{ "url": "https://..." }` |
| POST multipart | `/v1/files/analyze` | pole pliku `file` → `{ "text": "..." }` |
| GET | `/v1/assets` | `{ "items": [...] }` lub `{ "assets": [...] }` |
| POST | `/v1/assets` | `kind`, `title`, opcjonalnie `mime_type`, `text_content`, `content_base64`, `url` |
| DELETE | `/v1/assets/{id}` | status 2xx |

Rekord wiadomości powinien zawierać `role`, `content` oraz `id` (klient przesyła stabilny identyfikator, a backend zapisuje go idempotentnie) i `created_at`. Rekord zasobu powinien zawierać `id`, `kind`, `title`, opcjonalnie `mime_type`, `created_at`, `url`, `content_base64`, `text_content`. W przypadku prywatnych URL obrazów serwer powinien zwracać URL podpisany lub publiczny; zwykły `Image.network` nie dodaje tokenu Bearer.

## Ważne kwestie produkcyjne

- Klucz dostawcy modelu (np. OpenAI) musi być wyłącznie na backendzie, nigdy w aplikacji mobilnej.
- Backend powinien mieć limity zapytań, limity rozmiaru uploadu, walidację MIME i zawartości plików, kontrolę dostępu do zasobów oraz politykę retencji danych.
- Endpoint rejestracji powinien mieć ochronę przed nadużyciami (np. kod aktywacyjny, ograniczenia rate-limit / WAF). Obecny klient nie wysyła kodu aktywacyjnego, więc serwer musi obsłużyć ten model rejestracji lub kontrakt trzeba rozszerzyć.
- Historia jest zapisywana przez osobne żądania `saveMessage`. Backend powinien atomowo wiązać wiadomości z właścicielem tokenu i rozmową.
- Wersja nie może być uznana za zgodną z Twoim serwerem, dopóki rzeczywiste endpointy i odpowiedzi nie zostaną przetestowane.

## Kontrola jakości

W tym środowisku nie ma zainstalowanego Flutter SDK ani Dart SDK, dlatego nie mogę uczciwie potwierdzić wyniku `flutter analyze`, testów ani kompilacji APK. Wykonaj powyższe polecenia w środowisku Flutter; wszelkie błędy z analizatora należy rozwiązać przed publikacją.
