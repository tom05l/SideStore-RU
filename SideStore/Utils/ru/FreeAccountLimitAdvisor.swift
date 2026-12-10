//
//  FreeAccountLimitAdvisor.swift
//  SideStore-RU
//
//  Warns BEFORE installing when a free Apple ID is close to its limits:
//   • 3 active sideloaded apps (SideStore itself counts);
//   • 10 App IDs per 7 days (every new app uses 1 App ID plus 1 per extension).
//
//  Uses only data SideStore already keeps locally (active apps, App IDs of the
//  active team), so the numbers are as fresh as the last sync with Apple.
//  It never blocks anything: the user can always continue. Needs proper testing.
//

import Foundation
import CoreData
import SideSign

@MainActor
enum FreeAccountLimitAdvisor {

    /// Warn when this many App IDs (or fewer) remain.
    static let lowAppIDThreshold = 2

    /// Human readable warnings in Russian. Empty when nothing to warn about.
    static func warnings() -> [String] {
        let context = DatabaseManager.shared.viewContext
        guard let team = DatabaseManager.shared.activeTeam(in: context), team.type == .free else {
            return []
        }

        var result: [String] = []

        // 1. Active apps (3 for a free Apple ID)
        if !UserDefaults.standard.isAppLimitDisabled, let limit = UserDefaults.standard.activeAppsLimit {
            let used = InstalledApp.fetchActiveApps(in: context)
                .filter { ($0.team?.type ?? .unknown) == .free }
                .map(\.requiredActiveSlots)
                .reduce(0, +)

            if used >= limit {
                result.append("Активных приложений уже \(used) из \(limit). Если это новое приложение, SideStore попросит отключить одно из активных, иначе новое будет неактивным. Обновление уже установленного приложения места не занимает.")
            } else if used == limit - 1 {
                result.append("Активных приложений \(used) из \(limit): это приложение займёт последнее свободное место.")
            }
        }

        // 2. App IDs (10 per 7 days for a free Apple ID)
        let appIDs = team.appIDs
        let remaining = Team.maximumFreeAppIDs - appIDs.count
        if remaining <= lowAppIDThreshold {
            var text: String
            if remaining <= 0 {
                text = "App ID закончились (\(appIDs.count) из \(Team.maximumFreeAppIDs) за 7 дней). Новое приложение установить не получится, пока старые App ID не освободятся. Обновлять уже установленные приложения можно."
            } else {
                text = "Осталось App ID: \(remaining) из \(Team.maximumFreeAppIDs) на эту неделю. Каждое новое приложение тратит 1 App ID и ещё по одному на каждое расширение (виджеты и т. п.)."
            }
            if let nextFree = appIDs.compactMap(\.expirationDate).filter({ $0 > Date() }).min() {
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "ru_RU")
                formatter.dateStyle = .medium
                formatter.timeStyle = .short
                text += " Ближайший App ID освободится: \(formatter.string(from: nextFree))."
            }
            result.append(text)
        }

        return result
    }
}
