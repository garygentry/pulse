import SwiftUI
import AppShell
import Diagnostics
import PulseKit

/// App version and build, and the contract version the app speaks.
struct AboutSection: View {
  private let version: AppVersionInfo
  private let requirement: ContractRequirement

  init(version: AppVersionInfo = .main, requirement: ContractRequirement = .current) {
    self.version = version
    self.requirement = requirement
  }

  var body: some View {
    Section {
      row(SettingsStrings.aboutVersion, value: Text(verbatim: version.displayString))
        .accessibilityIdentifier("settings.about.version")
      row(SettingsStrings.aboutContract, value: Text(Self.contractValue(requirement)))
        .accessibilityIdentifier("settings.about.contract")
    } header: {
      Text(SettingsStrings.aboutHeader)
        .foregroundStyle(Tone.supportingText)
    }
  }

  /// "Speaks contract 1.0" for `ContractRequirement.current`.
  static func contractValue(_ requirement: ContractRequirement) -> LocalizedStringResource {
    SettingsStrings.aboutContractValue(requirement.headerValue)
  }

  private func row(_ label: LocalizedStringResource, value: Text) -> some View {
    AdaptiveStack {
      Text(label)
        .frame(maxWidth: .infinity, alignment: .leading)
      value
        .foregroundStyle(Tone.supportingText)
        .fixedSize(horizontal: false, vertical: true)
    }
    .accessibilityElement(children: .combine)
  }
}
