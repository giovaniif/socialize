import SwiftUI
import WebKit

/// Disposable, local examples. Never sign in or send messages from this view.
struct SampleSession: View {
    @State var platform: SocialPlatformID
    @Environment(\.dismiss) private var dismiss
    @State private var section = Section.feed
    @State private var query = ""
    @State private var story: Person?
    @State private var hideSponsored = true
    @State private var photosOnly = true
    @State private var reposts = RepostLimit.best
    @State private var messages: [String: [String]] = [:]

    private enum Section: String, CaseIterable {
        case feed = "Feed", search = "Search", inbox = "DMs", profile = "Profile"
        var icon: String {
            switch self {
            case .feed: "house"
            case .search: "magnifyingglass"
            case .inbox: "paperplane"
            case .profile: "person"
            }
        }
    }

    private struct Person: Identifiable {
        let name: String
        let id: String
        let color: Color
        let symbol: String
        let caption: String
    }

    private static let friends = [
        Person(name: "Mia Park", id: "miap", color: .indigo, symbol: "moon.stars.fill", caption: "First clear night in weeks."),
        Person(name: "Leo Cruz", id: "leoc", color: .teal, symbol: "water.waves", caption: "The tide is turning."),
        Person(name: "Ava Reed", id: "avar", color: .orange, symbol: "sunrise.fill", caption: "Worth the early start.")
    ]
    private static let me = Person(name: "You", id: "demo", color: .blue, symbol: "mountain.2.fill", caption: "Over the pass by noon.")

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Network", selection: $platform) {
                    ForEach(SocialPlatformID.allCases) { Text($0.displayName).tag($0) }
                }
                .pickerStyle(.segmented).padding(.horizontal).padding(.bottom, 8)
                Text("Sample data • Changes stay in this demo")
                    .font(.caption).foregroundStyle(.secondary).padding(.bottom, 8)
                Divider()
                switch section {
                case .feed: feed
                case .search: directory
                case .inbox:
                    List(Self.friends) { person in
                        NavigationLink { thread(person) } label: { row(person) }
                    }
                case .profile: profile(Self.me)
                }
                Divider()
                HStack {
                    ForEach(Section.allCases, id: \.self) { item in
                        Button { section = item } label: {
                            VStack(spacing: 4) {
                                Image(systemName: item.icon)
                                Text(item.rawValue).font(.caption)
                            }
                            .frame(maxWidth: .infinity, minHeight: 52).contentShape(Rectangle())
                        }
                        .foregroundStyle(section == item ? Color.accentColor : .primary)
                        .accessibilityAddTraits(section == item ? .isSelected : [])
                    }
                }
            }
            .navigationTitle("Socialize demo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .sheet(item: $story) { person in
                ZStack(alignment: .topTrailing) {
                    TabView(selection: Binding(get: { story?.id ?? person.id }, set: { id in
                        story = Self.friends.first { $0.id == id }
                    })) {
                        ForEach(Self.friends) { friend in artwork(friend).tag(friend.id) }
                    }
                    .tabViewStyle(.page)
                    Button("Close", systemImage: "xmark.circle.fill") { story = nil }
                        .labelStyle(.iconOnly).font(.title).padding().tint(.white)
                }
            }
        }
    }

    private var feed: some View {
        VStack(spacing: 10) {
            if platform == .instagram {
                HStack(spacing: 24) {
                    ForEach(Self.friends) { person in
                        Button { story = person } label: {
                            VStack {
                                avatar(person).padding(3).overlay(Circle().stroke(person.color, lineWidth: 2))
                                Text(person.name.split(separator: " ")[0]).font(.caption)
                            }
                        }
                        .accessibilityLabel("Story by " + person.name)
                    }
                }
            }
            VStack {
                Toggle("Hide sponsored posts", isOn: $hideSponsored)
                if platform == .instagram {
                    Toggle("Photos only", isOn: $photosOnly)
                } else {
                    HStack {
                        Text("Reposts per person")
                        Spacer()
                        Picker("Reposts per person", selection: $reposts) {
                            ForEach(RepostLimit.allCases) { Text($0.title).tag($0) }
                        }.labelsHidden()
                    }
                }
            }.padding(.horizontal).font(.subheadline)
            SampleFeed(platform: platform, hideSponsored: hideSponsored, photosOnly: photosOnly, reposts: reposts)
                .id(platform)
        }.padding(.top, 12)
    }

    private var directory: some View {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = Self.friends.filter {
            term.isEmpty || $0.name.localizedCaseInsensitiveContains(term) || ("@" + $0.id).localizedCaseInsensitiveContains(term)
        }
        return VStack {
            TextField("Name or @username", text: $query).textFieldStyle(.roundedBorder)
                .autocorrectionDisabled().textInputAutocapitalization(.never).padding(.horizontal)
            List(matches) { person in
                NavigationLink { profile(person) } label: { row(person) }
            }.overlay {
                if matches.isEmpty { ContentUnavailableView.search(text: term) }
            }
        }.padding(.top)
    }

    private func avatar(_ person: Person) -> some View {
        Image(systemName: person.symbol).foregroundStyle(.white)
            .frame(width: 44, height: 44).background(person.color.gradient, in: Circle())
    }

    private func row(_ person: Person) -> some View {
        HStack {
            avatar(person)
            VStack(alignment: .leading) {
                Text(person.name).bold()
                Text("@" + person.id).foregroundStyle(.secondary)
            }
        }
    }

    private func artwork(_ person: Person) -> some View {
        VStack(spacing: 24) {
            Text(person.name).bold()
            Image(systemName: person.symbol).font(.system(size: 84))
            Text(person.caption).font(.title3).multilineTextAlignment(.center)
        }
        .foregroundStyle(.white).padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LinearGradient(colors: [person.color, .black], startPoint: .topLeading, endPoint: .bottomTrailing))
    }

    private func profile(_ person: Person) -> some View {
        ScrollView {
            row(person).padding()
            if person.id != Self.me.id {
                NavigationLink("Message") { thread(person) }.buttonStyle(.bordered)
            }
            artwork(person).frame(height: 320).clipShape(RoundedRectangle(cornerRadius: 20)).padding()
        }
    }

    private func thread(_ person: Person) -> some View {
        let key = platform.rawValue + "/" + person.id
        return SampleConversation(messages: Binding(get: { messages[key, default: []] }, set: { messages[key] = $0 }))
            .navigationTitle(person.name)
    }
}

private struct SampleConversation: View {
    @Binding var messages: [String]
    @State private var draft = ""

    var body: some View {
        VStack {
            Text("Demo • Nothing is sent").font(.caption).foregroundStyle(.secondary)
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Want to join us for a hike?").padding(12).background(.quaternary, in: Capsule())
                        ForEach(messages.indices, id: \.self) { index in
                            Text(messages[index]).padding(12).foregroundStyle(.white)
                                .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 18))
                                .frame(maxWidth: .infinity, alignment: .trailing).id(index)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.onChange(of: messages.count) { _, count in scroll.scrollTo(count - 1) }
            }
            HStack {
                TextField("Demo message", text: $draft).textFieldStyle(.roundedBorder)
                Button("Send") { messages.append(draft); draft = "" }
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding()
    }
}

/// Exercise the production filters on bundled markup. The base URL selects the
/// correct script. No remote document, subresource, or session data is needed.
struct SampleFeed: UIViewRepresentable {
    let platform: SocialPlatformID
    let hideSponsored: Bool
    let photosOnly: Bool
    let reposts: RepostLimit

    private var config: String {
        if platform == .instagram {
            return #"{"mode":"following","photosOnlyInFeed":\#(photosOnly),"hideSuggestedAndAds":\#(hideSponsored)}"#
        }
        return #"{"mode":"following","repostLimit":\#(reposts.rawValue),"hidePromotedAndWhoToFollow":\#(hideSponsored)}"#
    }

    func makeUIView(context: Context) -> WKWebView { makePage() }

    func makePage() -> WKWebView {
        let settings = WKWebViewConfiguration()
        settings.websiteDataStore = .nonPersistent()
        let instagram = platform == .instagram
        let scripts = instagram ? InstagramScriptLoader.makeUserScripts(configJSON: config)
                                : XScriptLoader.makeUserScripts(configJSON: config)
        scripts.forEach(settings.userContentController.addUserScript)
        let page = WKWebView(frame: .zero, configuration: settings)
        page.allowsLinkPreview = false
        let baseURL = instagram ? "https://www.instagram.com/?variant=following" : "https://x.com/home"
        page.loadHTMLString(Self.styles + (instagram ? Self.photos : Self.posts), baseURL: URL(string: baseURL))
        return page
    }

    func updateUIView(_ page: WKWebView, context: Context) { apply(to: page) }

    func apply(to page: WKWebView) {
        let update = platform == .instagram ? "__SOCIALITE_UPDATE_CONFIG__" : "__SOCIALITE_X_UPDATE_CONFIG__"
        page.evaluateJavaScript("window.\(update)?.(\(config))", completionHandler: nil)
    }

    private static let styles = """
        <!doctype html><meta name="viewport" content="width=device-width,initial-scale=1">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
        <style>
        :root {color-scheme:light dark;font:-apple-system-body}
        body {margin:0 auto;max-width:640px}
        article {border-top:1px solid #8884;padding:15px 18px;line-height:1.35}
        small,span {font-size:14px;opacity:.75}
        p {margin:6px 0}
        .sky {height:160px;margin:12px 0;border-radius:14px;
          background:radial-gradient(circle at 72% 34%,#fff6ce 0 17px,transparent 18px),
          linear-gradient(154deg,transparent 59%,#12223e 59.3%),
          linear-gradient(28deg,#334477 39%,transparent 39.3%),
          linear-gradient(#352c77,#e78486 80%)}
        .sea {filter:hue-rotate(-54deg)}
        </style>
        """
    private static let photos = """
        <article><b>Mia Park</b> · <small>2m</small><div class="sky"></div>First clear night in weeks.</article>
        <article><b>Trail Club</b> · <span>Sponsored</span><p>Discover our new walking routes.</p></article>
        <article><b>Ava Reed</b> · <small>Video</small><video hidden></video><p>Sunrise in thirty seconds.</p></article>
        <article><b>Leo Cruz</b> · <small>1h</small><div class="sky sea"></div>The tide is turning.</article>
        """
    private static let posts = """
        <article><b>Mia Park</b> · <small>@miap</small><p>Clear skies tonight. Who’s bringing a telescope?</p></article>
        <article><span data-testid="placementTracking">Ad</span><p>Trail Club • Discover our new walking routes.</p></article>
        <article><span data-testid="socialContext">Mia Park reposted</span><p><b>Leo Cruz</b> · The tide is turning.</p>
        <a hidden href="/leoc/status/1">1h</a><small data-testid="like">12</small> likes</article>
        <article><span data-testid="socialContext">Mia Park reposted</span><p><b>Ava Reed</b> · Worth the early start.</p>
        <a hidden href="/avar/status/2">1h</a><small data-testid="like">86</small> likes</article>
        <article><b>Leo Cruz</b> · <small>@leoc</small><p>See you at the trailhead at nine.</p></article>
        """
}
