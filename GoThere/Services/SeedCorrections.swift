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

    private static func isOldLicense(_ countryId: String, _ title: String) -> Bool {
        countryId == "spain" && oldLicenseTitles.contains(title.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func fix(_ task: TaskItem) -> TaskItem {
        // Tasks saved before countryId existed are Spain tasks.
        guard isOldLicense(task.countryId ?? "spain", task.title) else { return task }
        var fixed = task
        fixed.title = licenseTitle
        fixed.description = licenseDescription
        fixed.links = licenseLinks
        return fixed
    }

    static func fix(_ task: DestinationTask) -> DestinationTask {
        guard isOldLicense(task.destinationId, task.title) else { return task }
        var fixed = task
        fixed.title = licenseTitle
        fixed.description = licenseDescription
        fixed.links = licenseLinks
        return fixed
    }
}
