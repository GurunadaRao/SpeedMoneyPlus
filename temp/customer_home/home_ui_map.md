# Feature: Home
- Purpose: Customer home dashboard with a personalized header, a looping promotional/product carousel, and a grid of available loan products.
- Folder: lib/features/home/
- State management: Provider/ChangeNotifier — AuthViewModel (current user), BannerViewModel (banners), ProductViewModel (products), LoanViewModel (customer applications / active loan), NotificationViewModel (unread count in header). Registered app-wide in lib/main.dart; NotificationViewModel is initialized by CustomerPortalShell.
- Screens: CustomerDashboardScreen

---
## Screen: CustomerDashboardScreen
- Route: /portal/dashboard
- Dart file: lib/features/home/presentation/screens/customer_dashboard_screen.dart (class CustomerDashboardScreen)
- Purpose: Landing portal screen that greets the customer, shows a looping card carousel, and offers quick access to loan products.

### Elements
| Element | Widget | Behavior / Validation |
| --- | --- | --- |
| Dashboard header | DashboardHeader (lib/features/home/presentation/widgets/dashboard_header.dart) | Shows a time-based greeting ("Good morning/afternoon/evening,") and the user's display name, falling back to "Applicant" when the name is empty or "Applicant". |
| Notification bell | InkWell with Semantics button label "Notifications" inside DashboardHeader | Shows an unread indicator when NotificationViewModel.unreadCount > 0; on tap calls context.push('/portal/notifications'). |
| Menu button | InkWell with Semantics button label "Open navigation menu" inside DashboardHeader | Calls optional onMenuTap if supplied; otherwise opens the nearest Scaffold end drawer, then the root portal shell end drawer, then a regular drawer as fallbacks. |
| Parallax banner carousel | AirIndiaParallaxCardScroll (lib/features/home/presentation/widgets/air_india_parallax_card_scroll.dart) | Looping PageView of carousel items; auto-advances every 5 seconds while not being touched, pauses on pointer down and restarts on pointer up; shows a page indicator when more than one item exists. |
| Carousel item: active loan | _ActiveLoanParallaxCard (internal to AirIndiaParallaxCardScroll) | Shows status label and stage note derived from LoanApplicationEntity (disbursed/approved/underReview/inProgress), amount from disbursedAmount ?? requestedAmount, and a "View Details" action; tap pushes '/portal/loans/{id}'. |
| Carousel item: product | _LoanProductParallaxCard (internal to AirIndiaParallaxCardScroll) | Shows product title, max amount, description, lowest interest rate and longest tenure tier, an "Apply Now" action, and the product logo with a generic fallback; tap goes to '/portal/apply?productId={id}' when no active loan, or '/portal/loans/{activeLoan.id}' when one exists. Reveals after image load or a safety timeout. |
| Carousel item: banner | _AirIndiaParallaxCard (internal to AirIndiaParallaxCardScroll) | Shows BannerModel title, subtitle, action text and image with a generic fallback graphic; tap calls context.go(banner.actionRoute) when a route is set, or redirects an apply action to the active loan with an AppToast.info message. A default welcome banner ("Instant Financial Freedom") is synthesized when no active loan, products, or banners exist. |
| "Loan Products" section heading | _LoanProductsSectionHeader | Static section label. |
| Loan products grid | LoanProductsGrid (in the screen file) | Watches ProductViewModel; displays the first four products as _DashboardProductCardItem tiles. Each tile shows title, "Up to {maxAmountLabel}", description, a contextual icon, the product image or a fallback illustration, and a chevron; tap calls _handleApply. |
| Active loan dialog | AlertDialog from _showActiveLoanNotice | Opened when _handleApply finds an active loan (pendingApplication, or disbursed-not-closed, or open). Shows "Active Loan in Progress", the single-loan policy text with truncated uppercase loan reference and the product title. "Got it, Keep Browsing" dismisses via Navigator.pop; "View My Active Loan Details" dismisses then calls context.push('/portal/loans/{activeLoan.id}'). |
| Pull-to-refresh | RefreshIndicator wrapping the scroll view | onRefresh calls _refreshDashboard(force: true). |
| Back handling | PopScope with canPop false | First back press within the window shows AppToast.info "Press back again to exit SpeedMoney"; a second press within 2 seconds calls SystemNavigator.pop(). |
| Footer | PoweredByFooter | Static "POWERED BY SpeedMoney Plus" label pinned to the end of the scroll content. |

### States
- Loading: ProductViewModel loading with an empty product list renders ProductCardSkeleton placeholders; the carousel renders _CarouselShimmerSkeleton while banners/products are loading, both lists are empty, and there is no active loan. Product tiles also hold a skeleton until their image resolves or a safety timeout elapses.
- Empty: LoanProductsGrid shows "No loan products available at this time"; the carousel falls back to a synthesized default welcome banner when there is no active loan, no products, and no banners.
- Error: UNKNOWN - check lib/features/home/presentation/viewmodels/banner_viewmodel.dart and lib/features/products/presentation/viewmodels/product_viewmodel.dart (both expose errorMessage, but the dashboard renders no error UI).
- Success: Carousel items and up to four product tiles render from loaded data.
- Offline / permission denied (if applicable): _setupNotifications calls PushNotificationService.requestPermission(uid: user.id); any exception is only debugPrinted, with no UI feedback.

### Data
- Reads: AuthViewModel.currentUser; BannerViewModel.isLoading / activeBanners; ProductViewModel.isLoading / products; LoanViewModel.customerApplications / pendingApplication / hasPendingApplication; NotificationViewModel.unreadCount via DashboardHeader. Underlying sources are the banners collection (BannerViewModel) and Firestore loan_products filtered to status == 'active' (ProductViewModel).
- Writes: None directly. Calls BannerViewModel.fetchBanners, ProductViewModel.fetchProducts, LoanViewModel.fetchCustomerApplications(user.id), and PushNotificationService.requestPermission(uid) on init, user change, lifecycle resume, and pull-to-refresh.

### Navigation
- Comes from: the router's global redirect sends unauthenticated /portal/* visits, public marketing routes, and authenticated auth routes to /portal/dashboard; onboardingRedirect forwards completed onboarding here; the BackFallbackScope fallback used by other /portal screens and the router error builder also point here.
- Goes to: /portal/notifications (header bell); /portal/apply?productId={id}&productType={title}&amount={maxAmount} (product tile tap with no active loan); /portal/loans/{activeLoan.id} (active-loan dialog link, active-loan carousel card, product carousel card when an active loan exists, or an apply banner tap when an active loan exists); banner.actionRoute via context.go (when a banner defines one); the portal shell drawer via DashboardHeader.

### Notes
- _refreshDashboard runs in a post-frame callback, again when the signed-in user id changes (didChangeDependencies), and on AppLifecycleState.resumed; it does not run on every rebuild.
- The carousel uses a large initial page multiple so forward and backward swiping can loop; with more than one item itemCount is null for endless paging, and the page index wraps with modulo.
- Product tiles and product carousel cards each resolve the logo image through an ImageStream with a 3-second safety timer before revealing the card; image errors also reveal the card with a fallback illustration.
- The dashboard itself has no BackFallbackScope because it is the root portal destination; back-to-exit is handled by its own PopScope.

---
