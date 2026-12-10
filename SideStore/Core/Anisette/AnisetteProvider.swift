//
//  AnisetteProvider.swift
//  SideStore
//
//  Created by Magesh K on 8/9/26.
//  Copyright © 2026 SideStore. All rights reserved.
//
//  SideStore-RU: automatic fallback between On-Device Anisette (ODA) and
//  remote anisette servers. The source selected in settings is tried first;
//  if it fails, the other source is tried automatically, so the user does not
//  have to switch anything by hand. Needs proper testing on real devices.
//

import Foundation
import SideSign

enum AnisetteProvider {

    enum Source: String {
        case onDevice = "on-device (ODA)"
        case remote = "remote servers"
    }

    /// Fetches anisette data.
    /// - Parameters:
    ///   - handler: UI handler used to ask about outdated V1 servers.
    ///   - preferAlternateSource: when `true`, the source that is NOT selected in
    ///     settings is tried first. Used to retry a sign-in after Apple rejected
    ///     the anisette data (e.g. ADI errors -45061 / -45063).
    static func fetch(handler: AnisetteServerHandler? = nil, preferAlternateSource: Bool = false) async throws -> ALTAnisetteData {
        let preferred: Source = UserDefaults.standard.useOnDeviceAnisette ? .onDevice : .remote
        let alternate: Source = (preferred == .onDevice) ? .remote : .onDevice
        let order: [Source] = preferAlternateSource ? [alternate, preferred] : [preferred, alternate]

        var firstError: Error?
        for (attempt, source) in order.enumerated() {
            debugLog("[ANISETTE] Attempt \(attempt + 1)/\(order.count): source = \(source.rawValue)")
            do {
                let data = try await fetch(from: source, handler: handler)
                if attempt > 0 {
                    debugLog("[ANISETTE] Fallback succeeded: anisette obtained from \(source.rawValue)")
                }
                return data
            } catch {
                if isCancellation(error) {
                    debugLog("[ANISETTE] Cancelled while fetching from \(source.rawValue)")
                    throw error
                }
                debugLog("[ANISETTE] Source \(source.rawValue) failed: \(error.localizedDescription)")
                if firstError == nil {
                    firstError = error
                }
            }
        }

        debugLog("[ANISETTE] All anisette sources failed")
        throw firstError ?? AnisetteError.allServersFailed
    }

    /// Drops cached remote anisette so that the next fetch asks a server again.
    static func clearCachedData() {
        SideSign.AnisetteDataManager.shared.clearCache()
    }

    private static func fetch(from source: Source, handler: AnisetteServerHandler?) async throws -> ALTAnisetteData {
        switch source {
        case .onDevice:
            debugLog("[AnisetteProvider] Fetching anisette via On-Device Anisette (ODA)...")
            return try await OnDeviceAnisetteManager.shared.fetchAnisetteData()
        case .remote:
            debugLog("[AnisetteProvider] Fetching anisette via remote server...")
            return try await fetchRemote(handler: handler)
        }
    }

    private static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let portalError = error as? DeveloperPortalError, case .userCancelled = portalError { return true }
        let nsError = error as NSError
        return nsError.domain == NSCocoaErrorDomain && nsError.code == NSUserCancelledError
    }

    private static func fetchRemote(handler: AnisetteServerHandler? = nil) async throws -> ALTAnisetteData {
        let serverUrlStrings = await AnisetteServersManager.shared.getActiveServerURLs()
        let servers = serverUrlStrings.compactMap { URL(string: $0) }
        guard !servers.isEmpty else {
            throw AnisetteError.noServersConfigured
        }

        let lastServer = UserDefaults.standard.menuAnisetteURL
        let startIndex = servers.firstIndex(where: { $0.absoluteString == lastServer }) ?? 0

        let provider = SideSign.AnisetteDataManager.shared
        let existingBlob = AnisetteConfigManager.shared.anisetteAdiBlob.flatMap { Data(base64Encoded: $0) }
        let identifier = await AnisetteConfigManager.shared.resolveDeviceIdentifier()
        let headers = await AnisetteConfigManager.shared.makeRequestHeaders()

        let (anisetteData, newAdiBlob) = try await provider.fetchAnisetteDataWithFailover(
            servers: UserDefaults.standard.disableAnisetteRotation ? [servers[startIndex]] : servers,
            startIndex: startIndex,
            identifier: identifier,
            existingAdiBlob: existingBlob,
            headers: headers,
            onError: { error in
                if let anisetteError = error as? SideSign.AnisetteError,
                   case .outdatedV1Server(let serverURL, _) = anisetteError {
                    if UserDefaults.standard.defaultServerURL == serverURL.absoluteString {
                        return true
                    }
                    if let handler = handler {
                        let shouldContinue = try await handler.warnOutdatedAnisetteServer()
                        if shouldContinue {
                            UserDefaults.standard.defaultServerURL = serverURL.absoluteString
                        }
                        return shouldContinue
                    }
                }
                return false
            },
            onSuccess: { successfulServer in
                UserDefaults.standard.menuAnisetteURL = successfulServer.absoluteString
                debugLog("[AnisetteProvider] Successfully fetched Anisette data from \(successfulServer.absoluteString)")
            }
        )

        if let freshBlob = newAdiBlob {
            AnisetteConfigManager.shared.anisetteAdiBlob = freshBlob.base64EncodedString()
        }

        return anisetteData
    }
}
