// Backend is http://192.168.6.56:5000.
// All API endpoints are centralized here.

class SharedPrefsConstants {
  static const String authToken = "qapp_access_token";
  static const String refreshToken = "qapp_refresh_token";
  static const String tokenType = "qapp_token_type";
  static const String userNumber = "qapp_phone";
  static const String userJson = "qapp_user_json";
  static const String userName = "qapp_name";
  static const String userAbout = "qapp_about";
}

class AppConstants {
  static const String baseUrl = "http://192.168.1.9:5000";
  // static const String baseUrl =
  //     "https://overcoat-effects-yippee.ngrok-free.dev";

  // SMS OTP Provider
  static const String otpAuthKey =
      "fS8kKJICPakfP_wcelEJf7I5QfS2Q4RViwE7sEpRxGs";
  static const String sendOtpUrl = "https://apitxt.com/api/sendOTP";

  // Auth APIs
  static const String sendPhoneApi = "/api/v1/login-mobile/phone";
  static const String verifyOtpApi = "/api/v1/login-mobile/verify-otp";
  static const String saveNameApi = "/api/v1/login-mobile/profile/name";
  static const String savePhotoApi = "/api/v1/login-mobile/profile/photo";
  static const String skipPhotoApi = "/api/v1/login-mobile/profile/skip-photo";
  static const String refreshTokenApi = "/api/v1/login-mobile/refresh";
  static const String logoutApi = "/api/v1/login-mobile/logout";

  // Chat & Conversation APIs
  static const String chatConversations = "/api/v1/chat/conversations";
  static const String chatDirect = "/api/v1/chat/direct";
  static const String chatPeers = "/api/v1/chat/peers";
  static const String chatUnreadCount = "/api/v1/chat/unread-count";
  static const String chatContactAliasApi = "/api/v1/chat/contact-alias";

  // Group APIs
  static const String groupApi = "/api/v1/group";

  // Media APIs
  static const String mediaUploadApi = "/api/v1/media";

  // Status (Stories) APIs
  static const String statusApi = "/api/v1/status";
  static const String statusFeedApi = "/api/v1/status/feed";
  static const String statusMyApi = "/api/v1/status/my";
  static const String statusPreviewLinkApi = "/api/v1/status/preview-link";

  // User Block / Unblock & Report APIs
  static const String updateUserPhotoApi = "/api/v1/user/me/photo";
  static const String userBlockApi = "/api/v1/user/block";
  static const String userUnblockApi = "/api/v1/user/unblock";
  static const String userBlockedListApi = "/api/v1/user/blocked-list";
  static const String userReportApi = "/api/v1/user/report";
  static const String errorReportApi = "/api/v1/error-report";
  static const String deviceTokenApi = "/api/v1/user/device-token";
  static const String userWarningsApi = "/api/v1/user/warnings";
  static String userWarningAckApi(String warningId) =>
      "/api/v1/user/warnings/$warningId/acknowledge";

  // Voice & Video Call APIs
  static const String voiceCallInitiateApi = "/api/v1/voice-call/initiate";
  static const String videoCallInitiateApi = "/api/v1/video-call/initiate";
  static const String groupCallInitiateApi = "/api/v1/voice-call/group-initiate";
  static const String voiceCallTokenApi = "/api/v1/voice-call/token";
  static const String videoCallTokenApi = "/api/v1/video-call/token";
  static const String voiceCallAcceptApi = "/api/v1/voice-call/accept";
  static const String voiceCallRejectApi = "/api/v1/voice-call/reject";
  static const String voiceCallEndApi = "/api/v1/voice-call/end";
  static const String videoCallEndApi = "/api/v1/video-call/end";
  static const String voiceCallHistoryApi = "/api/v1/voice-call/history";
  static String voiceCallStatusApi(String callId) =>
      "/api/v1/voice-call/status/$callId";

  // Call Feedback APIs
  static const String callFeedbackConfigApi = "/api/call-feedback/config";
  static const String callFeedbackPendingApi = "/api/call-feedback/pending";
  static const String callFeedbackMyApi = "/api/call-feedback/my";
  static const String callFeedbackSubmitApi = "/api/call-feedback";
  static const String callFeedbackSkipApi = "/api/call-feedback/skip";
  static const String callFeedbackShownApi = "/api/call-feedback/shown";

  // AI Assistant APIs
  static const String aiVoiceCommandApi = "/api/v1/ai/voice-command";
  static const String aiExecuteActionApi = "/api/v1/ai/execute-action";

  // Dynamic endpoint builders
  static String chatMessagesApi(String chatId) =>
      "/api/v1/chat/$chatId/messages";
  static String chatReadApi(String chatId) => "/api/v1/chat/$chatId/read";
  static String chatPinApi(String chatId) => "/api/v1/chat/$chatId/pin";
  static String chatFavoriteApi(String chatId) =>
      "/api/v1/chat/$chatId/favorite";
  static String chatMuteApi(String chatId) => "/api/v1/chat/$chatId/mute";
  static String chatClearApi(String chatId) => "/api/v1/chat/$chatId/clear";
  static String chatDeleteApi(String chatId) => "/api/v1/chat/$chatId";
  static String chatExportApi(String chatId) => "/api/v1/chat/$chatId/export";
  static String chatWallpaperApi(String chatId) =>
      "/api/v1/chat/$chatId/wallpaper";
  static String chatMessageApi(String messageId) =>
      "/api/v1/chat/message/$messageId";
  static String chatMessageHistoryApi(String messageId) =>
      "/api/v1/chat/message/$messageId/history";
  static String chatMessageReportEditApi(String messageId) =>
      "/api/v1/chat/message/$messageId/report-edit";
  static String chatMessageReactionApi(String messageId) =>
      "/api/v1/chat/message/$messageId/reaction";
  static String groupDetailsApi(String groupId) => "/api/v1/group/$groupId";
  static String groupInviteCodeApi(String groupId) =>
      "/api/v1/group/$groupId/invite-code";
  static String groupInviteCodeResetApi(String groupId) =>
      "/api/v1/group/$groupId/invite-code/reset";
  static String groupPreviewByCodeApi(String code) =>
      "/api/v1/group/preview-by-code/$code";
  static const String groupJoinByCodeApi = "/api/v1/group/join-by-code";
  static String groupMembersApi(String groupId) =>
      "/api/v1/group/$groupId/members";
  static String groupLeaveApi(String groupId) => "/api/v1/group/$groupId/leave";
  static String groupAdminApi(String groupId) => "/api/v1/group/$groupId/admin";
  static String statusViewApi(String statusId) =>
      "/api/v1/status/$statusId/view";
  static String statusViewersApi(String statusId) =>
      "/api/v1/status/$statusId/viewers";
  static String statusLikeApi(String statusId) =>
      "/api/v1/status/$statusId/like";
  static String statusDeleteApi(String statusId) => "/api/v1/status/$statusId";
  static String mediaTypeUploadApi(String type) => "/api/v1/media/$type";
}
