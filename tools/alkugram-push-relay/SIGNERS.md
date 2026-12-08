# AlkuGram: своя подпись и пуш-уведомления

Если вы подписываете AlkuGram своим сертификатом (а не ставите из TestFlight), у сборки другой bundle id и другая
команда Apple. Telegram не шлёт пуши в AlkuGram напрямую: их доставляет ретранслятор `push.alkugram.lol`, а Apple
принимает пуш для приложения только с ключом APNs той команды, которая его подписала. Поэтому ретранслятору нужен
**ваш** ключ.

## Что нужно

- **Платный Apple Developer аккаунт** (или доступ к нему у того, кто продал сертификат). На бесплатном Apple ID
  пушей нет вообще.
- **Ключ APNs** этого аккаунта: developer.apple.com ▸ Certificates, IDs & Profiles ▸ Keys ▸ «+» ▸ Apple Push
  Notifications service (APNs). Скачивается один раз, файл `AuthKey_XXXXXXXXXX.p8`. Если сертификат куплен у
  продавца и доступа к аккаунту нет, ключ нужно просить у продавца; без ключа уведомления не придут.
- **Explicit App ID** (не wildcard `*`) для приложения, например `com.vasya.alkugram`, с включёнными:
  - Push Notifications;
  - App Groups, группа строго `group.<ваш bundle id>`, например `group.com.vasya.alkugram` (приложение ищет
    группу по этому имени; с другой группой уведомления придут только заглушкой «Новое сообщение»).
- App ID для трёх расширений в сборке, все с той же App Group:
  - `<bundle id>.NotificationService` (обязательно: расшифровывает уведомления);
  - `<bundle id>.Share` («Поделиться»);
  - `<bundle id>.LiveActivity` (Dynamic Island).

  Share и LiveActivity можно удалить при подписи, если они не нужны.
- Профили (provisioning profiles) под эти App ID: development (пуши через sandbox) или ad hoc / distribution
  (production). Приложение само понимает, какой сервер Apple нужен, по профилю внутри.

## Подпись

Берите IPA, которую даёт владелец (не из TestFlight: та зашифрована). В подписывающей программе (Sideloadly,
ESign, Feather, fastlane `resign` и т. п.):

- замените bundle id на свой у приложения **и у всех расширений** (`com.alkugram.ios` → `com.vasya.alkugram`,
  `com.alkugram.ios.NotificationService` → `com.vasya.alkugram.NotificationService` и т. д.);
- проверьте, что в правах (entitlements) приложения и `NotificationService` есть `aps-environment` и
  `com.apple.security.application-groups` = `group.<ваш bundle id>`.

## Отправьте владельцу ретранслятора

Лично, не в общий чат:

1. файл `AuthKey_XXXXXXXXXX.p8`;
2. Key ID (10 символов, из имени файла и со страницы ключа);
3. Team ID (10 символов, developer.apple.com ▸ Membership);
4. bundle id приложения.

Ключ даёт право слать пуши во все приложения вашей команды, поэтому передавайте его только тому, кому доверяете.
Отозвать его можно в любой момент там же, в Keys (Revoke).

## Проверка

AlkuGram ▸ Настройки AlkuGram ▸ Пуш-уведомления: вверху написано, есть ли у ретранслятора ключ для вашей подписи.
Когда владелец добавит ключ, нажмите «Через ретранслятор» (или перезапустите приложение). Под строкой подписи
появится «подключено» у каждого аккаунта.

---

## Для владельца: добавить ключ

На сервере (`root@81.90.17.154`):

```sh
install -o root -g alkugram-push -m 640 AuthKey_XXXXXXXXXX.p8 /etc/alkugram-push/signers/
nano /etc/alkugram-push/signers.json
```

```json
{
  "com.vasya.alkugram": { "keyPath": "/etc/alkugram-push/signers/AuthKey_XXXXXXXXXX.p8", "keyId": "XXXXXXXXXX", "teamId": "YYYYYYYYYY" }
}
```

Ретранслятор перечитывает файл сам в течение минуты (или сразу: `systemctl kill -s HUP alkugram-push`).
Проверка: `curl https://push.alkugram.lol/topics/com.vasya.alkugram` → `{"supported":true}`.
Ошибки чтения видны в `journalctl -u alkugram-push`.
