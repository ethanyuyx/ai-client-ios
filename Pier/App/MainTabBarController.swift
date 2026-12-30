import UIKit

final class MainTabBarController: UITabBarController {
    override func viewDidLoad() {
        super.viewDidLoad()
        setupTabs()
        // Keep native iOS 26/27 floating Liquid Glass TabBar without legacy UIBlurEffect overrides
        tabBar.tintColor = PierTheme.accent
    }

    private func setupTabs() {
        let sessionsVC = SessionsViewController()
        let sessionsNav = UINavigationController(rootViewController: sessionsVC)
        sessionsNav.delegate = self
        sessionsNav.tabBarItem = UITabBarItem(
            title: "会话",
            image: UIImage(systemName: "bubble.left.and.text.bubble.right"),
            selectedImage: UIImage(systemName: "bubble.left.and.text.bubble.right.fill")
        )

        let devicesVC = DevicesViewController()
        let devicesNav = UINavigationController(rootViewController: devicesVC)
        devicesNav.delegate = self
        devicesNav.tabBarItem = UITabBarItem(
            title: "设备",
            image: UIImage(systemName: "hexagon"),
            selectedImage: UIImage(systemName: "hexagon.fill")
        )

        let settingsVC = SettingsViewController()
        let settingsNav = UINavigationController(rootViewController: settingsVC)
        settingsNav.delegate = self
        settingsNav.tabBarItem = UITabBarItem(
            title: "设置",
            image: UIImage(systemName: "slider.horizontal.3"),
            selectedImage: UIImage(systemName: "slider.horizontal.3")
        )

        viewControllers = [sessionsNav, devicesNav, settingsNav]
    }

    func syncTabBarVisibility(for navigationController: UINavigationController, animated: Bool) {
        let shouldHide = navigationController.viewControllers.count > 1
        setTabBarHidden(shouldHide, animated: animated)
        if !shouldHide {
            tabBar.isHidden = false
            tabBar.alpha = 1
        }
    }
}

extension MainTabBarController: UINavigationControllerDelegate {
    func navigationController(
        _ navigationController: UINavigationController,
        willShow viewController: UIViewController,
        animated: Bool
    ) {
        let isRoot = (navigationController.viewControllers.first === viewController)
        if !isRoot {
            // Pushing into chat detail: hide floating TabBar immediately
            setTabBarHidden(true, animated: animated)
        }
        // When popping back to root (including interactive swipe-back), keep TabBar hidden during
        // the transition so it never overlaps the sliding chat composer; restore it cleanly in didShow!
    }

    func navigationController(
        _ navigationController: UINavigationController,
        didShow viewController: UIViewController,
        animated: Bool
    ) {
        let isRoot = (navigationController.viewControllers.first === viewController)
        if isRoot {
            // Defer one runloop tick past UINavigationController's transition teardown so iOS 26/27
            // UITabBarController never drops the un-hide animation!
            DispatchQueue.main.async { [weak self, weak navigationController] in
                guard let self = self, let nav = navigationController else { return }
                guard nav.viewControllers.count <= 1 else { return }
                self.setTabBarHidden(false, animated: true)
                self.tabBar.isHidden = false
                self.tabBar.alpha = 1
            }
        } else {
            setTabBarHidden(true, animated: false)
        }
    }
}
