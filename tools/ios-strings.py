# iOS words that differ from the Android app, and words only the iPhone app has.
# Run: python3 tools/ios-strings.py <android res folder>  → Shared/Resources/{en,he}.lproj/Localizable.strings
import subprocess, sys, os, re
EN = {
 "auto_privacy": "Only the positions of your workplaces are saved: on this iPhone, in the iPhone's own backup and in backup files you make here. Where you are is never stored, shared or sent anywhere.",
 "auto_state_need_always": "On · needs location “Always”",
 "auto_allow_all_time": "Always",
 "auto_open_settings": "Location “Always” is needed. Open Settings → Work Log → Location.",
 "auto_open_settings_btn": "Open Settings",
 "auto_need_precise": "Auto check-in needs Precise Location",
 "tips_body": "• Tap the big button when you start and finish work.\n• Touch and hold it to check in or out at another time.\n• Use the tabs at the bottom for your week, month and all entries.\n• Tap a day in the month calendar to add an entry or mark a vacation or sick day.\n• Add the widgets, the Control Center button and Siri (“Check in with Work Log”).\n• ⚙ Settings: your work week, automatic check-in at work, pay and backups.",
 "settings_lock_hint": "Asks for Face ID, Touch ID or your passcode when you open the app after a minute away. Widgets and notifications still show your hours.",
 "lock_needs_screen_lock": "Set a passcode on the iPhone first",
 "settings_ongoing": "Show a live timer on the Lock Screen while I'm at work",
 "channel_at_work_desc": "A live timer on the Lock Screen and in the Dynamic Island while you are checked in",
 "payslip_not_found_pdf": "Couldn't read the numbers from this file. Please type them from the picture.",
 "settings_auto_backup": "Weekly backup to the Files app",
 "auto_backup_off": "Saves a backup once a week in Files › On My iPhone › Work Log (keeps the last 4).",
 "auto_backup_failed": "Couldn't save the backup",
 "report_saved_msg": "%@ is ready.",
 "notif_denied": "Notifications are off. You can turn them on in Settings → Work Log.",
 "battery_no_settings": "",
 "tab_today": "Today", "tab_week": "Week", "tab_month": "Month",
 "widget_control_name": "Check in / out",
 "widget_control_desc": "Check in or out from Control Center or the Lock Screen",
 "watch_open_phone": "Open Work Log on your iPhone once to connect.",
 "watch_waiting": "Will sync with your iPhone",
 "live_today": "Today",
 "live_keep": "Keep the timer on",
 "live_goal_at": "Goal at %@",
 "auto_tap_for_timer": "Tap to show the live timer.",
 "places_spots_used": "%1$d of %2$d spots used",
 "places_too_many": "You have %1$d spots, but an iPhone can watch only %2$d. The last ones don't check you in. Remove some spots.",
 "places_no_more_spots": "An iPhone can watch %d spots in all your workplaces together. Remove one to add another.",
 "err_not_saved": "Couldn't save. Check that the iPhone has free storage, then try again.",
 "siri_week": "This week: %1$@ of %2$@",
 "siri_not_checked_in": "You're not checked in.",
 "siri_already_in": "You're already checked in since %@.",
 "lock_unlock": "Unlock",
 "settings_widgets": "Widgets, Control Center and Siri",
 "settings_widgets_hint": "Touch and hold the Home Screen → Edit → Add Widget → Work Log. In Control Center tap + to add the Check in / out button. Ask Siri “Check in with Work Log”.",
 "payslip_pick_file": "Choose a file (PDF or picture)",
 "payslip_pick_photo": "Choose a photo",
 "payslip_scan": "Scan with the camera",
 "settings_notifications_off": "Notifications are off for Work Log",
 "open_settings": "Open Settings",
 "year_button": "Year",
 "more": "More",
 "edit": "Edit",
 "data_export": "Export this month",
 "settings_evening": "Evening hours",
 "settings_night": "Night hours",
 "watch_section": "Apple Watch",
 "watch_hint": "Install Work Log on your Apple Watch from the Watch app on your iPhone. Check in and out from your wrist and add the complication to a watch face.",
}
HE = {
 "auto_privacy": "רק המיקומים של מקומות העבודה נשמרים: באייפון הזה, בגיבוי של האייפון עצמו ובקובצי הגיבוי שיוצרים כאן. המקום שבו אתם נמצאים לא נשמר, לא משותף ולא נשלח לשום מקום.",
 "auto_state_need_always": "פועל · צריך הרשאת מיקום ”תמיד”",
 "auto_allow_all_time": "תמיד",
 "auto_open_settings": "צריך הרשאת מיקום ”תמיד”. פתחו הגדרות ← יומן עבודה ← מיקום.",
 "auto_open_settings_btn": "פתיחת הגדרות",
 "auto_need_precise": "כניסה אוטומטית צריכה מיקום מדויק",
 "tips_body": "• לחצו על הכפתור הגדול כשאתם מתחילים ומסיימים לעבוד.\n• לחיצה ארוכה עליו — כניסה או יציאה בשעה אחרת.\n• הלשוניות למטה: השבוע, החודש וכל הרשומות.\n• לחיצה על יום בלוח החודשי — הוספת רשומה או סימון חופשה או מחלה.\n• הוסיפו את הווידג׳טים, את הכפתור במרכז הבקרה ואת Siri.\n• ⚙ הגדרות: שבוע העבודה, כניסה אוטומטית בעבודה, שכר וגיבויים.",
 "settings_lock_hint": "מבקשת Face ID, ‏Touch ID או קוד גישה כשפותחים את האפליקציה אחרי דקה. ווידג׳טים והתראות עדיין מציגים את השעות.",
 "lock_needs_screen_lock": "קודם צריך להגדיר קוד גישה באייפון",
 "settings_ongoing": "הצגת טיימר חי במסך הנעילה בזמן העבודה",
 "channel_at_work_desc": "טיימר חי במסך הנעילה וב-Dynamic Island בזמן העבודה",
 "payslip_not_found_pdf": "לא ניתן לקרוא את המספרים מהקובץ. אנא הקלידו אותם מהתמונה.",
 "settings_auto_backup": "גיבוי שבועי לאפליקציית הקבצים",
 "auto_backup_off": "שומר גיבוי פעם בשבוע בקבצים › באייפון שלי › יומן עבודה (4 האחרונים נשמרים).",
 "auto_backup_failed": "לא ניתן לשמור את הגיבוי",
 "report_saved_msg": "%@ מוכן.",
 "notif_denied": "ההתראות כבויות. אפשר להפעיל אותן בהגדרות ← יומן עבודה.",
 "battery_no_settings": "",
 "tab_today": "היום", "tab_week": "שבוע", "tab_month": "חודש",
 "widget_control_name": "כניסה / יציאה",
 "widget_control_desc": "כניסה או יציאה ממרכז הבקרה או ממסך הנעילה",
 "watch_open_phone": "פתחו את יומן עבודה באייפון פעם אחת כדי לחבר.",
 "watch_waiting": "יסונכרן עם האייפון",
 "live_today": "היום",
 "live_keep": "להשאיר את הטיימר",
 "live_goal_at": "היעד ב־%@",
 "auto_tap_for_timer": "לחצו כדי להציג את הטיימר החי.",
 "places_spots_used": "%1$d מתוך %2$d נקודות בשימוש",
 "places_too_many": "יש %1$d נקודות, אבל אייפון יכול לעקוב רק אחרי %2$d. האחרונות לא ירשמו כניסה. הסירו כמה נקודות.",
 "places_no_more_spots": "אייפון יכול לעקוב אחרי %d נקודות בכל מקומות העבודה יחד. הסירו אחת כדי להוסיף אחרת.",
 "err_not_saved": "השמירה נכשלה. בדקו שיש מקום פנוי באייפון ונסו שוב.",
 "siri_week": "השבוע: %1$@ מתוך %2$@",
 "siri_not_checked_in": "לא נרשמה כניסה.",
 "siri_already_in": "כבר נרשמה כניסה מ-%@.",
 "lock_unlock": "פתיחה",
 "settings_widgets": "ווידג׳טים, מרכז הבקרה ו-Siri",
 "settings_widgets_hint": "לחיצה ארוכה על מסך הבית ← עריכה ← הוספת וידג׳ט ← יומן עבודה. במרכז הבקרה לחצו + כדי להוסיף את כפתור הכניסה / יציאה. אמרו ל-Siri ”כניסה ביומן עבודה”.",
 "payslip_pick_file": "בחירת קובץ (PDF או תמונה)",
 "payslip_pick_photo": "בחירת תמונה",
 "payslip_scan": "סריקה במצלמה",
 "settings_notifications_off": "ההתראות של יומן עבודה כבויות",
 "open_settings": "פתיחת הגדרות",
 "year_button": "שנה",
 "more": "עוד",
 "edit": "עריכה",
 "data_export": "ייצוא החודש",
 "settings_evening": "שעות ערב",
 "settings_night": "שעות לילה",
 "watch_section": "Apple Watch",
 "watch_hint": "התקינו את יומן עבודה בשעון מאפליקציית Watch באייפון. כניסה ויציאה מהיד, והוסיפו את הסיבוך לפני השעון.",
}
def esc(s): return s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n")
res = sys.argv[1]
english = {}
here = os.path.dirname(os.path.abspath(__file__))
out = os.path.join(here, "..", "Shared", "Resources")
for lang, src, extra in (("en", "values", EN), ("he", "values-iw", HE)):
    tmp = f"/tmp/{lang}.strings"
    subprocess.check_call([sys.executable, os.path.join(here, "strings2ios.py"), os.path.join(res, src, "strings.xml"), tmp])
    lines = open(tmp).read().splitlines()
    keys = {}
    for l in lines:
        m = re.match(r'^"([^"]+)" = ', l)
        if m: keys[m.group(1)] = l
    for k, v in extra.items(): keys[k] = f'"{k}" = "{esc(v)}";'
    if lang == "en": english = dict(keys)
    else:
        # words that are the same in every language (numbers, signs) exist only in English on Android
        for k, line in english.items():
            if k not in keys and not k.endswith("_one") and not k.endswith("_other"): keys[k] = line
    os.makedirs(os.path.join(out, f"{lang}.lproj"), exist_ok=True)
    with open(os.path.join(out, f"{lang}.lproj", "Localizable.strings"), "w") as f:
        f.write("/* Made by tools/ios-strings.py from the Android app's strings. */\n")
        f.write("\n".join(keys[k] for k in keys) + "\n")
    print(lang, len(keys))
