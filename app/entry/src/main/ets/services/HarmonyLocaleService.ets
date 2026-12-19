import { i18n } from '@kit.LocalizationKit';

/**
 * HarmonyOS @kit.LocalizationKit system language/locale probe.
 * Reads real OS language tag (`i18n.System.getSystemLanguage()` / `getSystemLocale()`)
 * so `AppLanguagePreference = 'system'` follows genuine device language changes cleanly.
 */
export class HarmonyLocaleService {
  public static getSystemLanguageTag(configLanguage?: string): string {
    if (typeof configLanguage === 'string' && configLanguage.trim().length > 0) {
      return configLanguage.trim();
    }
    try {
      const lang: string = i18n.System.getSystemLanguage();
      if (typeof lang === 'string' && lang.trim().length > 0) {
        return lang.trim();
      }
    } catch (_langErr) {
      // fallback to getSystemLocale below
    }
    try {
      const loc: string = i18n.System.getSystemLocale();
      if (typeof loc === 'string' && loc.trim().length > 0) {
        return loc.trim();
      }
    } catch (_locErr) {
      // fallback below
    }
    return 'zh-Hans-CN';
  }
}
