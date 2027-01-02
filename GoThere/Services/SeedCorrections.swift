import Foundation

/// Checklist tasks are copied into each user's account, so fixing a seed file does not
/// reach people who already have the task. This corrects wrong seed tasks as they are read.
/// The user's own fields (completed, due date, notes) are never touched.
///
/// Twin of SeedCorrections.kt in monroju/GoThere.
enum SeedCorrections {

    /// Spain has no exchange deal with the US (DGT list of 2026-06-26, checked 2026-12-24).
    private static let oldLicenseTitles: Set<String> = [
        "Exchange US driver's license for Spanish one (within 6 months)",
        "Exchange US driver's license for Spanish one (if applicable, within 6 months)",
    ]
    static let licenseTitle = "Get a Spanish driver's license (a US one can't be exchanged)"
    static let licenseDescription =
        "Spain has no license exchange deal with the US or any US state. Your US license is only valid for 6 months after you become a resident. To keep driving after that, you need the medical check, the theory exam and the practical test, so start early."
    static let licenseLinks = [AppLink(
        label: "DGT: Driving with a foreign license",
        url: "https://www.dgt.es/nuestros-servicios/permisos-de-conducir/permisos-extranjeros-y-de-fuerzas-y-cuerpos-de-seguridad/conducir-con-un-permiso-extranjero/"
    )]

    /// A second task (seeded by the Android app into the same account) whose title is fine
    /// but whose text left the exchange open.
    private static let oldLongTermDescription =
        "Confirm whether you must exchange, re-test, or obtain a Spanish license depending on your situation and bilateral agreements."
    static let longTermDescription =
        "A US license can't be exchanged in Spain, so staying long term means getting a Spanish one. If your license is from another country, check whether Spain has an exchange deal with it."

    private static func isOldLicense(_ countryId: String, _ title: String) -> Bool {
        countryId == "spain" && oldLicenseTitles.contains(title.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func fix(_ task: TaskItem) -> TaskItem {
        // Tasks saved before countryId existed are Spain tasks.
        var fixed = task
        if task.description?.trimmingCharacters(in: .whitespacesAndNewlines) == oldLongTermDescription {
            fixed.description = longTermDescription
            return fixed
        }
        guard isOldLicense(task.countryId ?? "spain", task.title) else { return task }
        fixed.title = licenseTitle
        fixed.description = licenseDescription
        fixed.links = licenseLinks
        return fixed
    }

    static func fix(_ task: DestinationTask) -> DestinationTask {
        var fixed = task
        if task.description?.trimmingCharacters(in: .whitespacesAndNewlines) == oldLongTermDescription {
            fixed.description = longTermDescription
            return fixed
        }
        guard isOldLicense(task.destinationId, task.title) else { return task }
        fixed.title = licenseTitle
        fixed.description = licenseDescription
        fixed.links = licenseLinks
        return fixed
    }
}
