import SwiftUI
import FirebaseCore
import FirebaseCrashlytics
import FirebaseMessaging
import PostHog

class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        if Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist") != nil {
            FirebaseApp.configure()
            // Crash reports only: no user id is attached. Off in debug builds.
            #if DEBUG
            Crashlytics.crashlytics().setCrashlyticsCollectionEnabled(false)
            #else
            Crashlytics.crashlytics().setCrashlyticsCollectionEnabled(true)
            #endif
        }
        let phConfig = PostHogConfig(
            apiKey: "phc_zdWSqHah9LiyNqn38H2i3E48XPv5acrWsXedfUWVGSLb",
            host: "https://eu.i.posthog.com"
        )
        phConfig.captureApplicationLifecycleEvents = true
        PostHogSDK.shared.setup(phConfig)
        Analytics.registerSuperProperties()
        InstallAttribution.resolveOnce()
        PushNotificationService.shared.configureOnLaunch()
        FirstWeekTrialService.bootstrap()
        return true
    }

    func application(_ application: UIApplication,
                     didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Messaging.messaging().apnsToken = deviceToken
    }
}

@main
struct GoThereApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var authService = AuthService.shared
    @StateObject private var themeVM = ThemeViewModel()
    @StateObject private var purchaseManager = PurchaseManager.shared
    @StateObject private var countrySelection = CountrySelection.shared

    var body: some Scene {
        WindowGroup {
            Group {
                if authService.isAuthenticated {
                    MainTabView()
                        .environmentObject(themeVM)
                        .environmentObject(purchaseManager)
                        .environmentObject(countrySelection)
                        .onAppear {
                            Analytics.setDestination(countrySelection.current)
                            Analytics.onboardingStep(.onboardingCompleted)
                        }
                } else {
                    LoginView()
                        .environmentObject(themeVM)
                        .environmentObject(purchaseManager)
                        .environmentObject(countrySelection)
                        .onAppear { Analytics.onboardingStep(.onboardingStarted) }
                }
            }
            .preferredColorScheme(themeVM.colorScheme)
            .onOpenURL { DeepLinkRouter.shared.open($0) }
        }
    }
}
