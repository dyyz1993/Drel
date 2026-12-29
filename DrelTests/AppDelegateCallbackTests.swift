import XCTest
import UIKit
import UserNotifications
@testable import Drel

final class AppDelegateCallbackTests: XCTestCase {
    /// Optional Objective-C delegate methods moved into separate extensions
    /// must still be discoverable by the two system dispatchers.
    @MainActor
    func testSystemCallbacksAreExposed() {
        let delegate = AppDelegate()
        let callbacks = [
            #selector(UIApplicationDelegate.application(_:open:options:)),
            #selector(UIApplicationDelegate.application(_:didRegisterForRemoteNotificationsWithDeviceToken:)),
            #selector(UIApplicationDelegate.application(_:didFailToRegisterForRemoteNotificationsWithError:)),
            #selector(UIApplicationDelegate.application(_:didReceiveRemoteNotification:fetchCompletionHandler:)),
            #selector(UNUserNotificationCenterDelegate.userNotificationCenter(_:willPresent:withCompletionHandler:)),
            #selector(UNUserNotificationCenterDelegate.userNotificationCenter(_:didReceive:withCompletionHandler:))
        ]
        for callback in callbacks {
            XCTAssertTrue(delegate.responds(to: callback), NSStringFromSelector(callback))
        }
    }
}
