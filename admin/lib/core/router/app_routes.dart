/// Every path in the admin console. Screens and the nav model use these constants, never string literals.
abstract final class AppRoutes {
  static const splash = '/splash';
  static const login = '/admin/login';
  static const lock = '/admin/lock';

  // Workspace
  static const home = '/admin/home';
  static const notifications = '/admin/notifications';

  // Applications: one queue per stage of the loan, then "all"
  static const underReview = '/admin/under-review'; // UNDER_REVIEW: documents and decisions
  static const approved = '/admin/approved'; // APPROVED: bank, agreement and payout still to do
  static const active = '/admin/active'; // ACTIVE: money paid out, repaying
  static const closed = '/admin/closed';
  static const rejected = '/admin/rejected';
  static const requests = '/admin/requests'; // every application, with a status filter
  static String request(String loanId) => '/admin/requests/$loanId';

  // Business
  static const products = '/admin/products';
  static const productCreate = '/admin/products/create';
  static String productEdit(String productId) => '/admin/products/$productId/edit';
  static const charges = '/admin/charges';

  // Customer service
  static const grievances = '/admin/grievances';
  static String grievance(String grvId) => '/admin/grievances/$grvId';
  static const dataRequests = '/admin/data-requests';

  // Money corrections
  static const adjustments = '/admin/adjustments';
  static const paymentReviews = '/admin/payment-reviews';
  static const watchlist = '/admin/risk/watchlist';
  static const chargebacks = '/admin/risk/chargebacks';
  static const accounting = '/admin/accounting';
  static const config = '/admin/config';
  static const audit = '/admin/audit';
  static const security = '/admin/security';
  static const staffSecurity = '/admin/security/staff';
  static const agentPerformance = '/admin/agents/performance';
  static const analytics = '/admin/analytics';
  static const agents = '/admin/agents';
  static const agentCreate = '/admin/agents/create';
  static String agent(String agentId) => '/admin/agents/$agentId';
  static const handovers = '/admin/handovers';
  static const customers = '/admin/users';
  static String customer(String uid) => '/admin/users/$uid';
  static const profileRequests = '/admin/profile-requests';
  static const banners = '/admin/banners';
  static const bannerCreate = '/admin/banners/create';
  static String bannerEdit(String bannerId) => '/admin/banners/$bannerId/edit';

  /// Old paths and the bare root land on the new home.
  static const legacyRedirects = {'/': home, '/login': login, '/home': home, '/admin': home};
}
