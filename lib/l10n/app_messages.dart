import 'package:qapp/l10n/app_lang.dart';

/// Centralized client-side error and status message localizer.
/// Defaults to English ('en') and adapts to the selected language in Settings.
class AppMessages {
  AppMessages._();

  static const Map<String, Map<String, String>> _translations = {
    'Network Error': {
      'hing': 'Network Error',
      'hi': 'नेटवर्क त्रुटि',
      'ur': 'نیٹ ورک خرابی',
    },
    'Unable to connect to the server or internet. Please check your connection.': {
      'hing': 'Server ya internet se connect nahi ho pa rahe hain. Kripya apna connection check karein.',
      'hi': 'सर्वर या इंटरनेट से कनेक्ट नहीं हो पा रहे हैं। कृपया अपना कनेक्शन जांचें।',
      'ur': 'سرور یا انٹرنیٹ سے رابطہ نہیں ہو پا رہا۔ براہ کرم اپنا کنکشن چیک کریں۔',
    },
    'OK': {
      'hing': 'Theek hai',
      'hi': 'ठीक है',
      'ur': 'ٹھیک ہے',
    },
    'Session expired. Please log in again': {
      'hing': 'Session khatam ho gayi, dubara login karo',
      'hi': 'सेशन समाप्त हो गया है, कृपया दोबारा लॉग इन करें',
      'ur': 'سیشن ختم ہو گیا ہے، براہ کرم دوبارہ لاگ ان کریں',
    },
    'Unable to reach the server': {
      'hing': 'Server tak nahi pahunch sake',
      'hi': 'सर्वर तक नहीं पहुँच सके',
      'ur': 'سرور تک نہیں پہنچ سکے',
    },
    'No Internet connection': {
      'hing': 'Internet connection nahi hai',
      'hi': 'इंटरनेट कनेक्शन नहीं है',
      'ur': 'انٹرنیٹ کنکشن نہیں ہے',
    },
    'Request timed out': {
      'hing': 'Request time out ho gayi',
      'hi': 'अनुरोध का समय समाप्त हो गया',
      'ur': 'درخواست کا وقت ختم ہو گیا',
    },
    'Access denied': {
      'hing': 'Access denied',
      'hi': 'पहुँच अस्वीकृत',
      'ur': 'رسائی مسترد',
    },
    'Account Blocked': {
      'hing': 'Account Block Ho Gaya',
      'hi': 'अकाउंट ब्लॉक किया गया',
      'ur': 'اکاؤنٹ بلاک کر دیا گیا',
    },
    'Your account has been suspended or blocked.': {
      'hing': 'Aapka account suspend ya block kar diya gaya hai.',
      'hi': 'आपका अकाउंट सस्पेंड या ब्लॉक कर दिया गया है।',
      'ur': 'آپ کا اکاؤنٹ معطل یا بلاک کر دیا گیا ہے۔',
    },
    'Official Warning': {
      'hing': 'Official Warning',
      'hi': 'आधिकारिक चेतावनी',
      'ur': 'باضابطہ وارننگ',
    },
    'Enter 6-digit OTP': {
      'hing': '6 digit OTP daalo',
      'hi': '6 अंकों का OTP दर्ज करें',
      'ur': '6 ہندسوں کا OTP درج کریں',
    },
    'Please enter your name': {
      'hing': 'Naam daalo',
      'hi': 'कृपया अपना नाम दर्ज करें',
      'ur': 'براہ کرم اپنا نام درج کریں',
    },
    'Mic permission or speech service is unavailable': {
      'hing': 'Mic permission ya speech service available nahi hai',
      'hi': 'माइक अनुमति या स्पीच सेवा उपलब्ध नहीं है',
      'ur': 'مائیک کی اجازت یا اسپیچ سروس دستیاب نہیں ہے',
    },
    'Profile photo updated!': {
      'hing': 'Profile photo update ho gayi!',
      'hi': 'प्रोफ़ाइल फ़ोटो अपडेट हो गई!',
      'ur': 'پروفائل تصویر اپ ڈیٹ ہو گئی!',
    },
    'Please enter media, link, or text status': {
      'hing': 'Kripya media, link ya text status enter karein',
      'hi': 'कृपया मीडिया, लिंक या टेक्स्ट स्टेटस दर्ज करें',
      'ur': 'براہ کرم میڈیا، لنک یا ٹیکسٹ اسٹیٹس درج کریں',
    },
    'Status updated!': {
      'hing': 'Status update ho gaya!',
      'hi': 'स्टेटस अपडेट हो गया!',
      'ur': 'اسٹیٹس اپ ڈیٹ ہو گیا!',
    },
    'No recent status updates': {
      'hing': 'Koi recent status nahi hai',
      'hi': 'कोई हालिया स्टेटस नहीं है',
      'ur': 'کوئی حالیہ اسٹیٹس نہیں ہے',
    },
    'No views yet': {
      'hing': 'Abhi tak kisi ne nahi dekha',
      'hi': 'अभी तक किसी ने नहीं देखा',
      'ur': 'ابھی تک کسی نے نہیں دیکھا',
    },
    'Failed to load image': {
      'hing': 'Image load nahi hui',
      'hi': 'छवि लोड नहीं हुई',
      'ur': 'تصویر لوڈ نہیں ہو سکی',
    },
    'Unable to open image': {
      'hing': 'Image open nahi ho saki',
      'hi': 'छवि खोली नहीं जा सकी',
      'ur': 'تصویر کھولی نہیں جا سکی',
    },
    'Could not load image from server or file may be corrupted.': {
      'hing': 'Server se image load nahi ho payi ya file corrupt ho sakti hai.',
      'hi': 'सर्वर से छवि लोड नहीं हो सकी या फ़ाइल खराब हो सकती है।',
      'ur': 'سرور سے تصویر لوڈ نہیں ہو سکی یا فائل خراب ہو سکتی ہے۔',
    },
  };

  static String t(String englishText, [String? langCode]) {
    final code = langCode ?? AppLang.instance.code;
    if (code == 'en') return englishText;
    return _translations[englishText]?[code] ?? englishText;
  }
}
