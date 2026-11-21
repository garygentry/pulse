import Foundation

/// Settings' resource bundle and display strings. Each member is a literal-key initialiser call so string extraction
/// fills `Localizable.xcstrings`.
enum SettingsStrings {
  static var bundle: LocalizedStringResource.BundleDescription { .atURL(Bundle.module.bundleURL) }

  static var serversHeader: LocalizedStringResource {
    LocalizedStringResource("settings.servers.header", defaultValue: "Servers", bundle: bundle,
                            comment: "Section header: the saved servers.")
  }
  static var serversAdd: LocalizedStringResource {
    LocalizedStringResource("settings.servers.add", defaultValue: "Add server", bundle: bundle,
                            comment: "Row that opens the add-server flow.")
  }
  static var serverHint: LocalizedStringResource {
    LocalizedStringResource("settings.server.hint", defaultValue: "Switches to this server", bundle: bundle,
                            comment: "VoiceOver hint on a non-active server row.")
  }
  static var serverPending: LocalizedStringResource {
    LocalizedStringResource("settings.server.pending", defaultValue: "Saving", bundle: bundle,
                            comment: "VoiceOver value of a server row while a change to it is being saved.")
  }
  static var serverRename: LocalizedStringResource {
    LocalizedStringResource("settings.server.rename", defaultValue: "Rename", bundle: bundle,
                            comment: "Server row action: rename the server.")
  }
  static var serverRemove: LocalizedStringResource {
    LocalizedStringResource("settings.server.remove", defaultValue: "Remove", bundle: bundle,
                            comment: "Server row action: remove the server (asks for confirmation).")
  }
  static var renameTitle: LocalizedStringResource {
    LocalizedStringResource("settings.rename.title", defaultValue: "Rename server", bundle: bundle,
                            comment: "Rename sheet title.")
  }
  static var renameField: LocalizedStringResource {
    LocalizedStringResource("settings.rename.field", defaultValue: "Nickname", bundle: bundle,
                            comment: "Rename sheet: label of the nickname field.")
  }
  static var renameSave: LocalizedStringResource {
    LocalizedStringResource("settings.rename.save", defaultValue: "Save", bundle: bundle,
                            comment: "Rename sheet: commit button.")
  }
  static var renameCancel: LocalizedStringResource {
    LocalizedStringResource("settings.rename.cancel", defaultValue: "Cancel", bundle: bundle,
                            comment: "Rename sheet: cancel button.")
  }
  static func renameFooter(host: String) -> LocalizedStringResource {
    LocalizedStringResource("settings.rename.footer %@", defaultValue: "Leave empty to use \(host).", bundle: bundle,
                            comment: "Rename sheet footer. The argument is the server's host.")
  }
  static func removeTitle(nickname: String) -> LocalizedStringResource {
    LocalizedStringResource("settings.remove.title %@", defaultValue: "Remove \(nickname)?", bundle: bundle,
                            comment: "Remove confirmation title. The argument is the server's nickname.")
  }
  static func removeMessage(nickname: String, address: String) -> LocalizedStringResource {
    LocalizedStringResource(
      "settings.remove.message %1$@ %2$@",
      defaultValue: "\(nickname) (\(address)) and everything Pulse stores for it will be removed from this iPhone.",
      bundle: bundle,
      comment: "Remove confirmation message. The arguments are the server's nickname and its address.")
  }
  static var removeConfirm: LocalizedStringResource {
    LocalizedStringResource("settings.remove.confirm", defaultValue: "Remove server", bundle: bundle,
                            comment: "Remove confirmation: the destructive button.")
  }
  static var diagnosticsHeader: LocalizedStringResource {
    LocalizedStringResource("settings.diagnostics.header", defaultValue: "Troubleshooting", bundle: bundle,
                            comment: "Section header above the Diagnostics row.")
  }
  static var diagnosticsRow: LocalizedStringResource {
    LocalizedStringResource("settings.diagnostics.row", defaultValue: "Diagnostics", bundle: bundle,
                            comment: "Row that opens the Diagnostics screen.")
  }
  static var aboutHeader: LocalizedStringResource {
    LocalizedStringResource("settings.about.header", defaultValue: "About", bundle: bundle,
                            comment: "Section header: facts about the app.")
  }
  static var aboutVersion: LocalizedStringResource {
    LocalizedStringResource("settings.about.version", defaultValue: "Version", bundle: bundle,
                            comment: "Row label: app version and build.")
  }
  static var aboutContract: LocalizedStringResource {
    LocalizedStringResource("settings.about.contract", defaultValue: "Contract", bundle: bundle,
                            comment: "Row label: the contract version the app speaks.")
  }
  static func aboutContractValue(_ version: String) -> LocalizedStringResource {
    LocalizedStringResource("settings.about.contract.value %@", defaultValue: "Speaks contract \(version)",
                            bundle: bundle,
                            comment: "Row value: the contract version the app speaks, e.g. \"1.0\".")
  }
  static var errorTitleSwitch: LocalizedStringResource {
    LocalizedStringResource("settings.error.title.switch", defaultValue: "Couldn't switch servers", bundle: bundle,
                            comment: "Alert title when switching the active server failed.")
  }
  static var errorTitleRename: LocalizedStringResource {
    LocalizedStringResource("settings.error.title.rename", defaultValue: "Couldn't rename server", bundle: bundle,
                            comment: "Alert title when renaming a server failed.")
  }
  static var errorTitleRemove: LocalizedStringResource {
    LocalizedStringResource("settings.error.title.remove", defaultValue: "Couldn't remove server", bundle: bundle,
                            comment: "Alert title when removing a server failed.")
  }
  static var errorMessage: LocalizedStringResource {
    LocalizedStringResource("settings.error.message", defaultValue: "Pulse couldn't save the change. Try again.",
                            bundle: bundle, comment: "Alert message for any failed server change.")
  }
  static var errorOK: LocalizedStringResource {
    LocalizedStringResource("settings.error.ok", defaultValue: "OK", bundle: bundle,
                            comment: "Alert button that dismisses a failure.")
  }
}
