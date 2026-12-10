//
//  AnisetteRejectionDetector.swift
//  SideStore-RU
//
//  Decides whether an error means "Apple (or the anisette provider) rejected
//  the anisette data", in which case it is worth retrying with the other
//  anisette source (on-device <-> remote servers).
//
//  ADI (Apple's anisette library) reports its failures as -45xxx codes,
//  e.g. -45061 and -45063. GSA error -36607 is also commonly caused by bad
//  anisette data. Needs proper testing: the list is based on reports, not on
//  official Apple documentation (there is none).
//

import Foundation
import SideSign

enum AnisetteRejectionDetector {

    /// GrandSlam / ADI codes that point at anisette problems.
    static let knownCodes: Set<Int> = [-45061, -45063, -45054, -45075, -36607]

    static func isAnisetteRejection(_ error: Error) -> Bool {
        if let portalError = error as? DeveloperPortalError, case .invalidAnisetteData = portalError {
            return true
        }
        if let anisetteError = error as? AnisetteError {
            switch anisetteError {
            case .invalidAnisetteData, .badServerResponse, .allServersFailed, .providerNotReady:
                return true
            default:
                break
            }
        }
        if let serverError = error as? ServerError, case .underlyingError(let code, _) = serverError {
            return isADICode(code)
        }

        let nsError = error as NSError
        if isADICode(nsError.code) && nsError.domain != NSURLErrorDomain {
            return true
        }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? Error, isAnisetteRejection(underlying) {
            return true
        }

        // Last resort: look for an ADI code in the text of the error.
        let text = "\(error) \(error.localizedDescription)"
        return firstADICode(in: text) != nil
    }

    static func isADICode(_ code: Int) -> Bool {
        if knownCodes.contains(code) { return true }
        return (-45999 ... -45000).contains(code)
    }

    /// Finds the first "-45xxx" or "-36607" code inside a text, if any.
    static func firstADICode(in text: String) -> Int? {
        guard let regex = try? NSRegularExpression(pattern: "(-45[0-9]{3}|-36607)(?![0-9])") else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              let matchRange = Range(match.range(at: 1), in: text) else { return nil }
        return Int(text[matchRange])
    }
}
