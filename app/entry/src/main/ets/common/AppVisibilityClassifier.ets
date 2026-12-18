import { AppVisibilityOutcome } from './ProbeModels';
import type { AppVisibilityItem } from './ProbeModels';
import { Sanitizer } from './Sanitizer';

export const BUNDLE_ERR_INVALID_LINK: number = 17700055;
export const BUNDLE_ERR_SCHEME_NOT_DECLARED: number = 17700056;
export const COMMON_ERR_INVALID_PARAM: number = 401;
export const COMMON_ERR_PERMISSION_DENIED: number = 201;

export class AppVisibilityClassifier {
  private static readonly HIERARCHICAL_SCHEME_RE: RegExp = /^[a-zA-Z][a-zA-Z0-9+.-]*:\/\//;
  private static readonly ANY_SCHEME_RE: RegExp = /^([a-zA-Z][a-zA-Z0-9+.-]*):/;

  public static hasHierarchicalSchemeSyntax(link: string): boolean {
    return AppVisibilityClassifier.HIERARCHICAL_SCHEME_RE.test(link.trim());
  }

  public static extractScheme(link: string): string {
    const match: RegExpExecArray | null = AppVisibilityClassifier.ANY_SCHEME_RE.exec(link.trim());
    if (match === null) {
      return '';
    }
    return match[1].toLowerCase();
  }

  public static classifySelfBundleSuccess(
    bundleName: string,
    versionName: string,
    versionCode: number
  ): AppVisibilityItem {
    return {
      name: '自身应用信息 (getBundleInfoForSelf)',
      queryTarget: bundleName,
      method: 'getBundleInfoForSelf',
      supported: true,
      outcome: AppVisibilityOutcome.AVAILABLE,
      errorCode: 0,
      statusText: `可用 (${AppVisibilityOutcome.AVAILABLE}) · version=${versionName} (${versionCode})`
    };
  }

  public static classifySelfBundleError(
    bundleName: string,
    errorCode: number,
    errorMessage: string
  ): AppVisibilityItem {
    const cleanMsg: string = Sanitizer.redactText(errorMessage);
    const outcome: AppVisibilityOutcome = errorCode === COMMON_ERR_PERMISSION_DENIED
      ? AppVisibilityOutcome.PERMISSION_RESTRICTED
      : AppVisibilityOutcome.UNKNOWN_ERROR;
    return {
      name: '自身应用信息 (getBundleInfoForSelf)',
      queryTarget: bundleName,
      method: 'getBundleInfoForSelf',
      supported: false,
      outcome: outcome,
      errorCode: errorCode,
      statusText: `失败 (${outcome}, code=${errorCode}): ${cleanMsg}`
    };
  }

  public static classifyCanOpenLinkSuccess(
    label: string,
    link: string,
    canOpen: boolean
  ): AppVisibilityItem {
    if (canOpen) {
      return {
        name: label,
        queryTarget: link,
        method: 'canOpenLink',
        supported: true,
        outcome: AppVisibilityOutcome.OPENABLE,
        errorCode: 0,
        statusText: `可打开=true (${AppVisibilityOutcome.OPENABLE})：系统存在可处理该 scheme 的已安装应用`
      };
    }
    return {
      name: label,
      queryTarget: link,
      method: 'canOpenLink',
      supported: false,
      outcome: AppVisibilityOutcome.NOT_OPENABLE,
      errorCode: 0,
      statusText: `不可打开 (${AppVisibilityOutcome.NOT_OPENABLE})：链接格式合法且 scheme 已声明，但当前设备无匹配的目标应用`
    };
  }

  public static classifyCanOpenLinkError(
    label: string,
    link: string,
    errorCode: number,
    errorMessage: string
  ): AppVisibilityItem {
    const cleanMsg: string = Sanitizer.redactText(errorMessage);
    if (errorCode === BUNDLE_ERR_INVALID_LINK) {
      const hint: string = AppVisibilityClassifier.hasHierarchicalSchemeSyntax(link)
        ? '链接格式不符合 HarmonyOS canOpenLink 规范'
        : '缺少 "://"，canOpenLink 要求 scheme:// 格式；此错误属于链接格式异常，不可误判为应用未安装';
      return {
        name: label,
        queryTarget: link,
        method: 'canOpenLink',
        supported: false,
        outcome: AppVisibilityOutcome.INVALID_LINK_FORMAT,
        errorCode: errorCode,
        statusText: `链接格式无效 (${AppVisibilityOutcome.INVALID_LINK_FORMAT}, code=${errorCode})：${hint}（${cleanMsg}）`
      };
    }
    if (errorCode === COMMON_ERR_INVALID_PARAM) {
      return {
        name: label,
        queryTarget: link,
        method: 'canOpenLink',
        supported: false,
        outcome: AppVisibilityOutcome.INVALID_PARAMETER,
        errorCode: errorCode,
        statusText: `参数异常 (${AppVisibilityOutcome.INVALID_PARAMETER}, code=${errorCode})：${cleanMsg}`
      };
    }
    if (errorCode === BUNDLE_ERR_SCHEME_NOT_DECLARED) {
      const scheme: string = AppVisibilityClassifier.extractScheme(link);
      return {
        name: label,
        queryTarget: link,
        method: 'canOpenLink',
        supported: false,
        outcome: AppVisibilityOutcome.SCHEME_NOT_DECLARED,
        errorCode: errorCode,
        statusText: `查询受限 (${AppVisibilityOutcome.SCHEME_NOT_DECLARED}, code=${errorCode})：scheme "${scheme}" 未配置在 module.json5 的 querySchemes 中，不可误判为应用未安装`
      };
    }
    if (errorCode === COMMON_ERR_PERMISSION_DENIED) {
      return {
        name: label,
        queryTarget: link,
        method: 'canOpenLink',
        supported: false,
        outcome: AppVisibilityOutcome.PERMISSION_RESTRICTED,
        errorCode: errorCode,
        statusText: `权限受限 (${AppVisibilityOutcome.PERMISSION_RESTRICTED}, code=${errorCode})：${cleanMsg}`
      };
    }
    return {
      name: label,
      queryTarget: link,
      method: 'canOpenLink',
      supported: false,
      outcome: AppVisibilityOutcome.UNKNOWN_ERROR,
      errorCode: errorCode,
      statusText: `调用异常 (${AppVisibilityOutcome.UNKNOWN_ERROR}, code=${errorCode})：${cleanMsg}`
    };
  }

  public static buildPrivilegedEnumerationBoundaryItem(): AppVisibilityItem {
    return {
      name: '全机已安装应用列表 (GET_BUNDLE_INFO_PRIVILEGED)',
      queryTarget: 'ohos.permission.GET_BUNDLE_INFO_PRIVILEGED',
      method: 'privilegedListCheck',
      supported: false,
      outcome: AppVisibilityOutcome.PERMISSION_RESTRICTED,
      errorCode: COMMON_ERR_PERMISSION_DENIED,
      statusText: `权限受限 (${AppVisibilityOutcome.PERMISSION_RESTRICTED})：官方仅对系统/特权应用开放，普通三方应用不申请特权权限，改用分类预设库 + 手动输入 bundleName`
    };
  }
}
