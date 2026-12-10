//
//  RussianErrorTranslator.swift
//  SideStore-RU
//
//  Turns raw errors (codes, HTML pages, English messages) into a short Russian
//  explanation: what happened and what to tap. The original error is still
//  written to the log, so nothing is lost for debugging.
//
//  Only error types that really exist in this code base are matched by type
//  (OperationError, DeveloperPortalError, AnisetteError, ServerError, URLError).
//  Everything else is matched by text as a fallback. Needs proper testing.
//

import Foundation
import SideSign

struct FriendlyError {
    let title: String
    let whatHappened: String
    let whatToDo: String

    /// Text for a toast / alert body.
    var message: String {
        "\(whatHappened)\n\nЧто сделать: \(whatToDo)"
    }
}

enum RussianErrorTranslator {

    /// Returns a Russian explanation, or nil when the error is not recognised
    /// (then the original text is shown as before).
    static func translate(_ error: Error) -> FriendlyError? {
        for candidate in errorChain(error) {
            if let friendly = translateTyped(candidate) {
                return friendly
            }
        }
        return translateByText(error)
    }

    // MARK: - Error chain

    /// The error itself plus wrapped / underlying errors, outermost first.
    static func errorChain(_ error: Error) -> [Error] {
        var result: [Error] = []
        var queue: [Error] = [error]
        while let current = queue.first, result.count < 12 {
            queue.removeFirst()
            result.append(current)
            if let wrapped = (current as? ALTWrappedError)?.wrappedError {
                queue.append(wrapped)
            }
            let nsError = current as NSError
            if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? Error {
                queue.append(underlying)
            }
            if let multiple = nsError.userInfo[NSMultipleUnderlyingErrorsKey] as? [Error] {
                queue.append(contentsOf: multiple)
            }
        }
        return result
    }

    // MARK: - Typed errors

    private static func translateTyped(_ error: Error) -> FriendlyError? {
        if error is CancellationError {
            return nil
        }
        if let operationError = error as? OperationError {
            return translateOperation(operationError)
        }
        if let portalError = error as? DeveloperPortalError {
            return translatePortal(portalError)
        }
        if let anisetteError = error as? AnisetteError {
            return translateAnisette(anisetteError)
        }
        if let serverError = error as? ServerError {
            return translateServer(serverError)
        }
        if let urlError = error as? URLError {
            return translateURL(urlError)
        }
        return nil
    }

    private static func translateOperation(_ error: OperationError) -> FriendlyError? {
        switch error {
        case .noVPN, .invalidVPN:
            return FriendlyError(
                title: "Не включён LocalDevVPN",
                whatHappened: "SideStore не может связаться с телефоном: VPN-туннель LocalDevVPN выключен или не отвечает.",
                whatToDo: "откройте приложение LocalDevVPN, нажмите «Connect», вернитесь в SideStore и повторите действие."
            )
        case .noConnection:
            return FriendlyError(
                title: "Нет подключения к сети",
                whatHappened: "Телефон не подключён к Wi‑Fi или сети, поэтому установка невозможна.",
                whatToDo: "подключитесь к Wi‑Fi (или включите мобильный интернет), включите LocalDevVPN и повторите."
            )
        case .invalidPairingFile, .pairingNotComplete, .unknownUDID:
            return FriendlyError(
                title: "Проблема с файлом сопряжения",
                whatHappened: "Файл сопряжения (pairing file) отсутствует или устарел. Без него SideStore не может устанавливать приложения.",
                whatToDo: "подключите iPhone к ПК, откройте iloader и выберите действие для pairing file (установить/заменить его для SideStore). Затем перезапустите SideStore."
            )
        case .minimuxerNotStarted:
            return FriendlyError(
                title: "Служба установки не запущена",
                whatHappened: "Внутренняя служба SideStore для связи с телефоном (minimuxer) ещё не запустилась.",
                whatToDo: "включите LocalDevVPN, полностью закройте SideStore (смахните из переключателя приложений) и откройте снова."
            )
        case .noDevice, .notReachable:
            return FriendlyError(
                title: "Телефон недоступен",
                whatHappened: "SideStore не смог подключиться к службам iPhone через VPN-туннель.",
                whatToDo: "переподключите LocalDevVPN (Disconnect → Connect) и повторите. Если не помогло, замените pairing file через iloader."
            )
        case .notAuthenticated:
            return FriendlyError(
                title: "Вы не вошли в Apple ID",
                whatHappened: "Для подписи приложений нужен вход в Apple ID.",
                whatToDo: "откройте «Настройки» в SideStore и войдите в Apple ID."
            )
        case .timedOut:
            return FriendlyError(
                title: "Превышено время ожидания",
                whatHappened: "Операция выполнялась слишком долго и была прервана.",
                whatToDo: "проверьте интернет и LocalDevVPN, затем повторите."
            )
        case .certificateExpired(let appName), .certificateRevoked(let appName):
            return FriendlyError(
                title: "Сертификат недействителен",
                whatHappened: "Сертификат, которым подписано «\(appName)», истёк или отозван.",
                whatToDo: "на вкладке «Мои приложения» нажмите «Обновить всё» (Refresh All) или переустановите приложение."
            )
        case .invalidApp, .missingAppBundle, .missingInfoPlist:
            return FriendlyError(
                title: "Повреждённый IPA",
                whatHappened: "Файл приложения не удалось прочитать: он повреждён или это не IPA для iPhone.",
                whatToDo: "скачайте IPA заново из надёжного источника и попробуйте ещё раз."
            )
        case .missingProvisioningProfile:
            return FriendlyError(
                title: "Нет профиля подписи",
                whatHappened: "Apple не выдал профиль для подписи этого приложения.",
                whatToDo: "выйдите из Apple ID и войдите снова в «Настройках», затем повторите установку."
            )
        default:
            return nil
        }
    }

    private static func translatePortal(_ error: DeveloperPortalError) -> FriendlyError? {
        switch error {
        case .incorrectCredentials:
            return FriendlyError(
                title: "Неверный Apple ID или пароль",
                whatHappened: "Apple не принял логин или пароль.",
                whatToDo: "проверьте адрес Apple ID и пароль (раскладку и Caps Lock) и войдите снова."
            )
        case .incorrectVerificationCode:
            return FriendlyError(
                title: "Неверный код подтверждения",
                whatHappened: "Шестизначный код двухфакторной аутентификации не подошёл или устарел.",
                whatToDo: "запросите новый код и введите его сразу, в течение пары минут."
            )
        case .appSpecificPasswordRequired:
            return FriendlyError(
                title: "Нужен пароль приложения",
                whatHappened: "Apple требует для этого аккаунта отдельный пароль приложения.",
                whatToDo: "на appleid.apple.com создайте «Пароль для приложения» и введите его вместо обычного пароля."
            )
        case .maximumAppIDLimitReached:
            return FriendlyError(
                title: "Лимит App ID исчерпан",
                whatHappened: "Бесплатный Apple ID позволяет создать не больше 10 App ID за 7 дней. Новых сейчас создать нельзя.",
                whatToDo: "подождите, пока старые App ID освободятся (до 7 дней), или установите приложение, которое уже было установлено раньше."
            )
        case .tooManyCertificates:
            return FriendlyError(
                title: "Слишком много сертификатов",
                whatHappened: "На аккаунте уже есть максимум сертификатов разработчика.",
                whatToDo: "согласитесь отозвать старый сертификат, когда SideStore предложит. Приложения, подписанные им, нужно будет обновить."
            )
        case .tooManyAttempts:
            return FriendlyError(
                title: "Слишком много попыток",
                whatHappened: "Apple временно ограничил вход из‑за частых попыток.",
                whatToDo: "подождите 15–30 минут и попробуйте снова."
            )
        case .invalidAnisetteData:
            return anisetteRejected(code: nil)
        case .accountRepairRequired:
            return FriendlyError(
                title: "Apple просит проверить аккаунт",
                whatHappened: "Apple требует подтвердить данные или принять условия для этого Apple ID.",
                whatToDo: "войдите на appleid.apple.com или в «Настройки» iPhone → ваше имя, выполните просьбу Apple и повторите вход."
            )
        case .requiresTwoFactorAuthentication, .invalid2FAResponse:
            return FriendlyError(
                title: "Ошибка двухфакторной проверки",
                whatHappened: "Не удалось завершить подтверждение входа кодом.",
                whatToDo: "повторите вход и введите новый код, пришедший на ваши устройства или по SMS."
            )
        case .noTeams:
            return FriendlyError(
                title: "Нет команды разработчика",
                whatHappened: "Apple не вернул ни одной команды для этого Apple ID.",
                whatToDo: "войдите один раз на developer.apple.com с этим Apple ID и примите соглашение, затем повторите."
            )
        default:
            return nil
        }
    }

    private static func translateAnisette(_ error: AnisetteError) -> FriendlyError? {
        switch error {
        case .badServerResponse(let statusCode, _):
            return FriendlyError(
                title: "Сервер anisette не отвечает",
                whatHappened: "Сервер anisette ответил ошибкой HTTP \(statusCode). Другие серверы и on-device anisette тоже не сработали.",
                whatToDo: "проверьте интернет и повторите через пару минут. Список серверов обновится автоматически."
            )
        case .allServersFailed, .noServersConfigured, .serverListFetchFailed:
            return FriendlyError(
                title: "Нет рабочего сервера anisette",
                whatHappened: "Ни один сервер anisette не ответил, и получить данные на самом телефоне тоже не удалось.",
                whatToDo: "проверьте интернет (попробуйте другой Wi‑Fi или мобильную сеть) и повторите через несколько минут."
            )
        case .downloadFailed, .sha256Mismatch, .invalidBase64Payload, .decompressionFailed, .missingRequiredLibs, .providerNotReady:
            return FriendlyError(
                title: "On-device anisette не готов",
                whatHappened: "Не удалось подготовить anisette на самом телефоне. Удалённые серверы тоже не помогли.",
                whatToDo: "проверьте интернет и повторите. SideStore сам переключается между телефоном и серверами."
            )
        case .invalidAnisetteData:
            return anisetteRejected(code: nil)
        default:
            return nil
        }
    }

    private static func translateServer(_ error: ServerError) -> FriendlyError? {
        switch error {
        case .underlyingError(let code, _) where AnisetteRejectionDetector.isADICode(code):
            return anisetteRejected(code: code)
        case .underlyingError(let code, let message):
            return FriendlyError(
                title: "Apple вернул ошибку \(code)",
                whatHappened: "Сервер Apple отказал в запросе. Его сообщение: «\(message)».",
                whatToDo: "повторите через несколько минут. Если ошибка повторяется, скопируйте лог («Настройки» → логи) и пришлите его."
            )
        case .badServerResponse(_, let payload), .invalidResponseFormat(let payload):
            if looksLikeHTML(payload) {
                return htmlInsteadOfData()
            }
            return nil
        default:
            return nil
        }
    }

    private static func translateURL(_ error: URLError) -> FriendlyError? {
        switch error.code {
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
            return FriendlyError(
                title: "Нет интернета",
                whatHappened: "Телефон сейчас не подключён к интернету.",
                whatToDo: "включите Wi‑Fi или мобильный интернет и повторите."
            )
        case .timedOut:
            return FriendlyError(
                title: "Сервер не ответил вовремя",
                whatHappened: "Сервер слишком долго не отвечал.",
                whatToDo: "проверьте интернет и повторите. Если включён сторонний VPN или прокси, выключите его (LocalDevVPN оставьте)."
            )
        case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
            return FriendlyError(
                title: "Сервер недоступен",
                whatHappened: "Не удалось подключиться к серверу: он недоступен или заблокирован в вашей сети.",
                whatToDo: "попробуйте другую сеть (мобильный интернет вместо Wi‑Fi) и повторите."
            )
        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate:
            return FriendlyError(
                title: "Ошибка защищённого соединения",
                whatHappened: "Не удалось установить защищённое соединение с сервером.",
                whatToDo: "проверьте, что на iPhone правильные дата и время (Настройки → Основные → Дата и время → «Автоматически»), и повторите."
            )
        default:
            return nil
        }
    }

    // MARK: - Text fallback

    private static func translateByText(_ error: Error) -> FriendlyError? {
        let text = errorChain(error)
            .map { "\($0) \($0.localizedDescription)" }
            .joined(separator: " ")

        if let code = AnisetteRejectionDetector.firstADICode(in: text) {
            return anisetteRejected(code: code)
        }
        if looksLikeHTML(text) {
            return htmlInsteadOfData()
        }

        let lower = text.lowercased()
        if lower.contains("503") && (lower.contains("anisette") || lower.contains("service unavailable")) {
            return FriendlyError(
                title: "Сервер временно недоступен (503)",
                whatHappened: "Сервер перегружен или на обслуживании.",
                whatToDo: "подождите пару минут и повторите. SideStore сам попробует другие серверы anisette."
            )
        }
        if lower.contains("maximum app id") || lower.contains("app id limit") {
            return translatePortal(DeveloperPortalError.maximumAppIDLimitReached(cause: ""))
        }
        if lower.contains("localdevvpn") || lower.contains("em_proxy") || lower.contains("vpn") {
            return translateOperation(OperationError.noVPN(reason: ""))
        }
        if lower.contains("pairing") {
            return translateOperation(OperationError.invalidPairingFile(reason: ""))
        }
        if lower.contains("3 apps") || lower.contains("active app limit") || lower.contains("maximum number of apps") {
            return FriendlyError(
                title: "Лимит 3 приложений",
                whatHappened: "С бесплатным Apple ID активными могут быть не больше 3 приложений (SideStore тоже считается).",
                whatToDo: "на вкладке «Мои приложения» сделайте одно приложение неактивным (Deactivate) или удалите его, затем повторите."
            )
        }
        return nil
    }

    // MARK: - Shared texts

    private static func anisetteRejected(code: Int?) -> FriendlyError {
        let codeText = code.map { " (код \($0))" } ?? ""
        return FriendlyError(
            title: "Apple отклонил данные anisette\(codeText)",
            whatHappened: "Apple не принял служебные данные устройства (anisette). SideStore уже автоматически попробовал другой источник: телефон или сервер.",
            whatToDo: "подождите 1–2 минуты и войдите снова. Если ошибка повторяется: «Настройки» → «Выйти», затем войдите заново."
        )
    }

    private static func htmlInsteadOfData() -> FriendlyError {
        FriendlyError(
            title: "Сервер вернул веб-страницу",
            whatHappened: "Вместо данных пришла HTML-страница: сервер на обслуживании или запрос перехватила сеть (например, Wi‑Fi с авторизацией).",
            whatToDo: "откройте Safari и проверьте, что интернет работает без входа на страницу Wi‑Fi, затем повторите."
        )
    }

    private static func looksLikeHTML(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.contains("<!doctype html") || lower.contains("<html") || lower.contains("</body>")
    }
}
