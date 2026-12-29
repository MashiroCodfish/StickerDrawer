import SwiftUI

struct SignInView: View {
    @ObservedObject var telegram: Telegram
    @EnvironmentObject private var languageStore: LanguageStore
    @State private var apiID = ""
    @State private var hash = ""
    @State private var country = CountryCodes.defaultCountry
    @State private var pickingCountry = false
    @State private var value = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(spacing: 12) {
                    Image(systemName: hero)
                        .font(.system(size: 40, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(width: 84, height: 84)
                        .background(LinearGradient(colors: [Color(red: 0.27, green: 0.77, blue: 1),
                                                            Color(red: 0, green: 0.47, blue: 0.92)],
                                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                                    in: Circle())
                        .shadow(color: Color.accentColor.opacity(0.16), radius: 14, y: 7)
                        .padding(.bottom, 8)
                    Text(headline).font(.system(.title, design: .rounded, weight: .bold))
                    if telegram.step == .credentials {
                        Text(L10n.string("signin.subtitle.credentials"))
                            .foregroundStyle(.secondary)
                    } else if !telegram.prompt.text.isEmpty {
                        Text(telegram.prompt.text).foregroundStyle(.secondary)
                    }
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)

                if telegram.step == .credentials {
                    VStack(spacing: 0) {
                        TextField(L10n.string("signin.field.apiId"), text: $apiID)
                            .keyboardType(.numberPad)
                            .padding(17)
                        Divider().padding(.leading, 17)
                        SecureField(L10n.string("signin.field.apiHash"), text: $hash)
                            .padding(17)
                    }
                    .background(.background, in: RoundedRectangle(cornerRadius: 17, style: .continuous))

                    Button(L10n.string("common.continue")) {
                        guard let credentials else { return }
                        telegram.configure(credentials)
                        hash = ""
                    }
                    .buttonStyle(PrimaryAction())
                    .disabled(credentials == nil)

                    Link(destination: URL(string: "https://my.telegram.org/apps")!) {
                        Label(L10n.string("signin.getCredentials"), systemImage: "arrow.up.right.square")
                    }
                    .frame(maxWidth: .infinity)
                } else if telegram.step == .connecting {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 8)
                } else if telegram.step == .storageError {
                    Button(L10n.string("common.retry")) { telegram.openLibrary() }
                        .buttonStyle(PrimaryAction())
                } else {
                    if telegram.step == .phone {
                        phoneInput
                    } else if telegram.step != .unsupported {
                        loginField.signInFieldStyle().id(telegram.step)
                    }

                    if telegram.step != .unsupported {
                        Button(telegram.submitting ? L10n.string("signin.verifying") : L10n.string("common.next")) {
                            let input = submission
                            Task { await telegram.submit(input) }
                        }
                        .buttonStyle(PrimaryAction())
                        .disabled(submission.isEmpty || telegram.submitting)
                    }

                    if telegram.step == .code || telegram.step == .email || telegram.step == .emailCode || telegram.step == .password || telegram.step == .unsupported {
                        Button(L10n.string(shouldRetry ? "common.retry" : "signin.changePhone")) {
                            Task { await telegram.changePhone() }
                        }
                        .frame(maxWidth: .infinity)
                        .disabled(telegram.submitting)
                    }

                    if !telegram.usesBundledCredentials {
                        Button(L10n.string("signin.editCredentials")) {
                            Task { await telegram.editCredentials() }
                        }
                        .frame(maxWidth: .infinity)
                        .foregroundStyle(.secondary)
                        .disabled(telegram.submitting)
                    }
                }
            }
            .padding(22)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle(L10n.string("app.name"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Menu {
                    Picker(L10n.string("language.title"), selection: $languageStore.language) {
                        ForEach(AppLanguage.allCases) { option in
                            Text(option.displayName(in: languageStore.language)).tag(option)
                        }
                    }
                    .id(languageStore.language.resolvedCode)
                } label: {
                    Image(systemName: "globe")
                        .accessibilityLabel(L10n.string("language.title"))
                }
            }
        }
        .sheet(isPresented: $pickingCountry) {
            CountryPickerSheet(selected: $country)
        }
        .onChange(of: telegram.step) { _ in value = "" }
    }

    private var shouldRetry: Bool {
        if case .custom = telegram.prompt { return true }
        return false
    }

    private var phoneInput: some View {
        VStack(spacing: 0) {
            Button { pickingCountry = true } label: {
                HStack(spacing: 10) {
                    Text(country.flag).font(.title3)
                    Text(country.name(locale: languageStore.language.locale))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer()
                    Text("+\(country.dialCode)")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Image(systemName: "chevron.right")
                        .font(.footnote.bold())
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 17)
                .padding(.vertical, 15)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Divider().padding(.leading, 17)

            HStack(spacing: 10) {
                if !value.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("+") {
                    Text("+\(country.dialCode)")
                        .font(.body.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                TextField(L10n.string("signin.field.phone"), text: $value)
                    .textContentType(.telephoneNumber)
                    .keyboardType(.phonePad)
            }
            .padding(.horizontal, 17)
            .padding(.vertical, 16)
        }
        .background(.background, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
    }

    private var headline: String {
        switch telegram.step {
        case .credentials: return L10n.string("signin.headline.credentials")
        case .phone: return L10n.string("signin.headline.phone")
        case .code, .emailCode: return L10n.string("signin.headline.code")
        case .email: return L10n.string("signin.headline.email")
        case .password: return L10n.string("signin.headline.password")
        case .connecting: return L10n.string("signin.headline.connecting")
        default: return L10n.string("signin.headline.default")
        }
    }

    private var hero: String {
        switch telegram.step {
        case .phone: return "phone.fill"
        case .code, .emailCode, .email: return "envelope.fill"
        case .password: return "lock.fill"
        default: return "paperplane.fill"
        }
    }

    private var credentials: Credentials? {
        Credentials.parse(idValue: apiID, hashValue: hash)
    }

    private var submission: String {
        switch telegram.step {
        case .phone: return CountryCodes.fullPhoneNumber(dialCode: country.dialCode, input: value)
        case .password: return value
        default: return value.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    @ViewBuilder private var loginField: some View {
        switch telegram.step {
        case .password:
            SecureField(L10n.string("signin.field.password"), text: $value)
                .textContentType(.password)
        case .email:
            TextField(L10n.string("signin.field.email"), text: $value)
                .keyboardType(.emailAddress)
        default:
            TextField(L10n.string("signin.field.code"), text: $value)
                .textContentType(.oneTimeCode)
                .keyboardType(telegram.expectsTextCode ? .default : .numberPad)
        }
    }
}

private struct CountryPickerSheet: View {
    @Binding var selected: CallingCountry
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var languageStore: LanguageStore
    @State private var query = ""

    var body: some View {
        NavigationStack {
            List(CountryCodes.search(query, locale: languageStore.language.locale)) { item in
                Button {
                    selected = item
                    dismiss()
                } label: {
                    HStack(spacing: 12) {
                        Text(item.flag).font(.title3)
                        Text(item.name(locale: languageStore.language.locale))
                            .foregroundStyle(.primary)
                        Spacer()
                        Text("+\(item.dialCode)")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                        if item.id == selected.id {
                            Image(systemName: "checkmark")
                                .foregroundStyle(Color.accentColor)
                                .font(.footnote.bold())
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .searchable(text: $query, prompt: L10n.string("signin.country.search"))
            .navigationTitle(L10n.string("signin.country.pickerTitle"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.string("common.close")) { dismiss() }
                }
            }
        }
    }
}

private extension View {
    func signInFieldStyle() -> some View {
        self.padding(17).background(.background, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

struct PrimaryAction: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline)
            .frame(maxWidth: .infinity).padding(.vertical, 16)
            .foregroundStyle(.white)
            .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
    }
}
