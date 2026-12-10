import SwiftUI

struct AuthView: View {
    @EnvironmentObject var store: Store
    @State private var signup = false
    @State private var login = ""
    @State private var name = ""
    @State private var email = ""
    @State private var password = ""
    @State private var invite = ""
    @State private var busy = false
    @State private var error: String?
    @State private var info: String?
    @State private var oauth = OAuthFlow()

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Image("Logo").resizable().scaledToFit().frame(width: 92).padding(.top, 40)
                Text("Muse").font(.system(size: 40, weight: .heavy)).foregroundColor(.white)
                Text(signup ? tr("Δημιούργησε λογαριασμό") : tr("Συνδέσου για να ακούσεις"))
                    .font(.headline).foregroundColor(Theme.muted)

                Picker("", selection: $signup) {
                    Text(tr("Σύνδεση")).tag(false)
                    Text(tr("Εγγραφή")).tag(true)
                }
                .pickerStyle(.segmented)

                VStack(spacing: 12) {
                    if signup {
                        // new accounts only through Google / Discord / Prentzas (email sign-up is closed on the server)
                        Text(tr("Η εγγραφή γίνεται με Google, Discord ή Prentzas ID.")).font(.subheadline).foregroundColor(Theme.muted).multilineTextAlignment(.center)
                        field(tr("Κωδικός πρόσκλησης (αν έχεις)"), $invite)
                    } else {
                        field(tr("Email ή όνομα χρήστη"), $login, keyboard: .emailAddress)
                        secure(tr("Κωδικός"), $password)
                    }
                }

                if let error {
                    Text(error).font(.subheadline).foregroundColor(Color(red: 1, green: 0.55, blue: 0.6)).multilineTextAlignment(.center)
                }
                if let info {
                    Text(info).font(.subheadline).foregroundColor(Theme.muted).multilineTextAlignment(.center)
                }

                if !signup {
                    Button(action: submit) {
                        ZStack {
                            if busy { ProgressView().tint(.white) } else { Text(tr("Σύνδεση")).font(.headline) }
                        }
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .background(Capsule().fill(Theme.gradient))
                    }
                    .disabled(busy)

                    HStack {
                        Rectangle().fill(Theme.card2).frame(height: 1)
                        Text(tr("ή")).font(.caption).foregroundColor(Theme.muted)
                        Rectangle().fill(Theme.card2).frame(height: 1)
                    }
                }

                oauthAssetButton("Prentzas ID", provider: "prentzas", asset: "PrentzasID")
                oauthButton("Google", provider: "google", systemImage: "g.circle.fill")
                oauthButton("Discord", provider: "discord", systemImage: "gamecontroller.fill")

                if !signup {
                    Button(tr("Ξέχασες τον κωδικό;")) { forgot() }
                        .font(.subheadline)
                        .foregroundColor(Theme.muted)
                        .padding(.top, 4)
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 40)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func field(_ title: String, _ text: Binding<String>, keyboard: UIKeyboardType = .default) -> some View {
        TextField(title, text: text)
            .keyboardType(keyboard)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 12).fill(Theme.card))
            .foregroundColor(.white)
    }

    private func secure(_ title: String, _ text: Binding<String>) -> some View {
        SecureField(title, text: text)
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 12).fill(Theme.card))
            .foregroundColor(.white)
    }

    private func oauthButton(_ title: String, provider: String, systemImage: String) -> some View {
        Button {
            error = nil
            busy = true
            oauth.start(provider: provider, store: store, invite: signup ? invite : "") { msg in
                busy = false
                error = msg
            }
        } label: {
            Label(tr("Συνέχεια με \(title)"), systemImage: systemImage)
                .font(.headline)
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .background(Capsule().stroke(Theme.card2, lineWidth: 1.5))
        }
        .disabled(busy)
    }

    private func oauthAssetButton(_ title: String, provider: String, asset: String) -> some View {
        Button {
            error = nil
            busy = true
            oauth.start(provider: provider, store: store, invite: signup ? invite : "") { msg in
                busy = false
                error = msg
            }
        } label: {
            HStack(spacing: 10) {
                Image(asset).resizable().scaledToFit().frame(width: 22, height: 22).clipShape(RoundedRectangle(cornerRadius: 4))
                Text(tr("Συνέχεια με \(title)")).font(.headline)
            }
            .foregroundColor(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .background(Capsule().stroke(Theme.card2, lineWidth: 1.5))
        }
        .disabled(busy)
    }

    private func submit() {
        error = nil
        info = nil
        busy = true
        Task {
            defer { busy = false }
            do {
                let auth = signup
                    ? try await API.shared.signup(name: name, email: email, password: password, invite: invite)
                    : try await API.shared.login(login.trimmingCharacters(in: .whitespaces), password)
                await store.signedIn(auth)
            } catch {
                self.error = error.isNetwork ? tr("Δεν ήταν δυνατή η σύνδεση με τον server") : error.localizedDescription
            }
        }
    }

    private func forgot() {
        let e = login.trimmingCharacters(in: .whitespaces)
        guard e.contains("@") else {
            error = tr("Γράψε το email σου πρώτα")
            return
        }
        Task {
            do {
                try await API.shared.forgot(e)
                info = tr("Αν υπάρχει λογαριασμός με αυτό το email, θα λάβεις οδηγίες.")
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
