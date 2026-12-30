import Foundation
import Observation
import Security
import StoreKit

/// The yearly plan, its one-time lower price, and whether the user has it.
///
/// No price is written anywhere in this app. Every figure on screen is the
/// App Store's own, in the user's own currency. When the App Store does not
/// answer, the screen says so and offers to try again.
@Observable
@MainActor
final class MembershipStore {
    enum State: Equatable { case idle, loading, loaded, unavailable }
    enum Outcome: Equatable { case bought, cancelled, pending, failed }

    /// Configuration, not pricing: App Store Connect decides what each costs.
    nonisolated static let yearlyID = "app.rork.gymlock.pro.yearly"
    /// The same year at the lower price, sold only on the one-time page.
    nonisolated static let offerID = "app.rork.gymlock.pro.yearly.offer"
    nonisolated static let monthlyID = "app.rork.gymlock.pro.monthly"
    nonisolated private static let allIDs = [yearlyID, offerID, monthlyID]

    static let shared = MembershipStore()

    private(set) var state: State = .idle
    private(set) var yearly: Product?
    private(set) var offer: Product?
    private(set) var isBusy = false
    private(set) var isEntitled = false

    @ObservationIgnored private var updates: Task<Void, Never>?

    /// Listens for purchases finished outside this screen: Ask to Buy, a
    /// renewal, a purchase on another device.
    func start() {
        guard updates == nil else { return }
        updates = Task { [weak self] in
            await self?.refreshEntitlement()
            for await result in Transaction.updates {
                guard case let .verified(transaction) = result else { continue }
                await transaction.finish()
                await self?.refreshEntitlement()
            }
        }
    }

    func load() async {
        guard state != .loading, state != .loaded else { return }
        state = .loading
        do {
            let products = try await Product.products(for: [Self.yearlyID, Self.offerID])
            yearly = products.first { $0.id == Self.yearlyID }
            offer = products.first { $0.id == Self.offerID }
            state = yearly == nil ? .unavailable : .loaded
        } catch {
            state = .unavailable
        }
        await refreshEntitlement()
    }

    func buy(_ product: Product) async -> Outcome {
        guard !isBusy else { return .cancelled }
        isBusy = true
        defer { isBusy = false }
        do {
            switch try await product.purchase() {
            case let .success(.verified(transaction)):
                await transaction.finish()
                isEntitled = true
                return .bought
            case .success(.unverified):
                return .failed
            case .userCancelled:
                return .cancelled
            case .pending:
                return .pending
            @unknown default:
                return .failed
            }
        } catch {
            return .failed
        }
    }

    /// Asks the App Store for earlier purchases. Returns whether one was found.
    func restore() async -> Bool {
        guard !isBusy else { return false }
        isBusy = true
        defer { isBusy = false }
        // Fully qualified: this app has its own `AppStore` type.
        try? await StoreKit.AppStore.sync()
        await refreshEntitlement()
        return isEntitled
    }

    func refreshEntitlement() async {
        var found = false
        for await result in Transaction.currentEntitlements {
            guard case let .verified(transaction) = result, transaction.revocationDate == nil else { continue }
            if Self.allIDs.contains(transaction.productID) { found = true }
        }
        isEntitled = found
    }

    // MARK: Price text

    /// "$4.17", the yearly price spread over twelve months.
    static func monthlyPrice(of product: Product) -> String {
        (product.price / 12).formatted(product.priceFormatStyle)
    }

    // MARK: Test builds

    /// True on a simulator, in a debug build and in a build signed for
    /// development. Never true for a build from the App Store or TestFlight.
    ///
    /// It lets the pages after the price be tested before the products exist
    /// in App Store Connect.
    nonisolated static let isTestBuild: Bool = {
        #if DEBUG || targetEnvironment(simulator)
        return true
        #else
        return Bundle.main.path(forResource: "embedded", ofType: "mobileprovision") != nil
        #endif
    }()
}

/// The lower price is shown once in a lifetime, not once per install, so the
/// note that it was shown lives in the Keychain.
nonisolated enum OneTimeOffer {
    private static let account = "gymlock.oneTimeOffer.shown"

    static var wasShown: Bool {
        var query = base
        query[kSecReturnData as String] = false
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
            || UserDefaults.standard.bool(forKey: account)
    }

    static func markShown() {
        UserDefaults.standard.set(true, forKey: account)
        var item = base
        item[kSecValueData as String] = Data([1])
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }

    #if DEBUG
    static func forget() {
        UserDefaults.standard.removeObject(forKey: account)
        SecItemDelete(base as CFDictionary)
    }
    #endif

    private static var base: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "app.rork.gymlock",
            kSecAttrAccount as String: account,
        ]
    }
}
