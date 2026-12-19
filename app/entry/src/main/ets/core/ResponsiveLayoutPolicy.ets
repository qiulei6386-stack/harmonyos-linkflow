export type ResponsiveBreakpoint = 'compact' | 'medium' | 'expanded';

export interface ResponsiveLayoutInput {
  windowWidthVp: number;
  windowHeightVp: number;
  fontScale: number;
  bottomSafeInsetVp: number;
}

export interface ResponsiveLayoutMetrics {
  breakpoint: ResponsiveBreakpoint;
  isNarrowPhone: boolean;
  isLandscape: boolean;
  isLargeFont: boolean;
  /** Maximum readable content width in vp (0 means full-bleed 100% on compact phone). */
  contentMaxWidthVp: number;
  horizontalPaddingVp: number;
  cardColumns: number;
  minTouchTargetVp: number;
  shouldWrapActionRow: boolean;
  bottomTabReservedInsetVp: number;
}

export type DeviceVerificationState =
  | 'verified_on_api26_phone'
  | 'pending_real_device_verification';

export interface DeviceCapabilityEntry {
  deviceFormFactor: 'phone' | 'foldable' | 'tablet' | 'pc_2in1';
  labelZh: string;
  vpnExtensionSupport: string;
  querySchemesPolicy: string;
  quickSurfacePolicy: string;
  verificationState: DeviceVerificationState;
  verificationLabelZh: string;
}

export const MIN_TOUCH_TARGET_VP: number = 44;

/**
 * Pure responsive layout & multi-device capability policy for HarmonyOS 7.0 (API 26)
 * covering narrow phones (320 vp), standard phones, unfolded foldables (600–839 vp),
 * landscape tablets / 2-in-1 (>= 840 vp), 1.5x large fonts, and bottom gesture safe areas.
 */
export class ResponsiveLayoutPolicy {
  public static compute(input: ResponsiveLayoutInput): ResponsiveLayoutMetrics {
    const w: number = Number.isFinite(input.windowWidthVp) && input.windowWidthVp > 0 ? input.windowWidthVp : 360;
    const h: number = Number.isFinite(input.windowHeightVp) && input.windowHeightVp > 0 ? input.windowHeightVp : 780;
    const fontScale: number = Number.isFinite(input.fontScale) && input.fontScale > 0 ? input.fontScale : 1.0;
    const bottomInset: number = Number.isFinite(input.bottomSafeInsetVp) && input.bottomSafeInsetVp > 0
      ? Math.round(input.bottomSafeInsetVp)
      : 0;

    let breakpoint: ResponsiveBreakpoint = 'compact';
    if (w >= 840) {
      breakpoint = 'expanded';
    } else if (w >= 600) {
      breakpoint = 'medium';
    }

    const isNarrowPhone: boolean = w <= 340;
    const isLandscape: boolean = w > h;
    const isLargeFont: boolean = fontScale >= 1.35;

    let contentMaxWidthVp: number = 0;
    let horizontalPaddingVp: number = 16;
    let cardColumns: number = 1;

    if (breakpoint === 'expanded') {
      contentMaxWidthVp = 860;
      horizontalPaddingVp = 28;
      cardColumns = isLargeFont ? 1 : 2;
    } else if (breakpoint === 'medium') {
      contentMaxWidthVp = 680;
      horizontalPaddingVp = 22;
      cardColumns = isLargeFont ? 1 : 2;
    } else {
      contentMaxWidthVp = 0;
      horizontalPaddingVp = isNarrowPhone ? 12 : 16;
      cardColumns = 1;
    }

    const shouldWrapActionRow: boolean = isNarrowPhone || isLargeFont || (breakpoint === 'compact' && w < 380);

    return {
      breakpoint: breakpoint,
      isNarrowPhone: isNarrowPhone,
      isLandscape: isLandscape,
      isLargeFont: isLargeFont,
      contentMaxWidthVp: contentMaxWidthVp,
      horizontalPaddingVp: horizontalPaddingVp,
      cardColumns: cardColumns,
      minTouchTargetVp: MIN_TOUCH_TARGET_VP,
      shouldWrapActionRow: shouldWrapActionRow,
      bottomTabReservedInsetVp: bottomInset
    };
  }

  /**
   * Honest per-device capability & real-device verification matrix.
   * Untested form factors explicitly carry `pending_real_device_verification`.
   */
  public static getDeviceCapabilityMatrix(): Array<DeviceCapabilityEntry> {
    return [
      {
        deviceFormFactor: 'phone',
        labelZh: '直板手机（HarmonyOS 7.0 / API 26）',
        vpnExtensionSupport: 'VpnExtensionAbility + trustedApplications/blockedApplications（已实机验证基础路由与启停）',
        querySchemesPolicy: 'module.json5 querySchemes 声明式按需检测（API 21+ 上限 200）',
        quickSurfacePolicy: '标准通知卡片已实现；桌面卡片与实况窗待真机渲染验证',
        verificationState: 'verified_on_api26_phone',
        verificationLabelZh: '手机已实测核心与分流（长测待补）'
      },
      {
        deviceFormFactor: 'foldable',
        labelZh: '折叠屏（展开态 600–839 vp）',
        vpnExtensionSupport: '复用标准 VpnExtensionAbility 与内容居中容器（<= 680 vp）',
        querySchemesPolicy: '与直板手机同属普通第三方应用 querySchemes 边界',
        quickSurfacePolicy: '展开/折叠切换不中断独立 VPN 扩展；实况窗待真机验证',
        verificationState: 'pending_real_device_verification',
        verificationLabelZh: '待真机验证'
      },
      {
        deviceFormFactor: 'tablet',
        labelZh: '平板电脑（横竖屏 >= 840 vp）',
        vpnExtensionSupport: '复用标准 VpnExtensionAbility 与居中阅读宽度（<= 860 vp）',
        querySchemesPolicy: '与直板手机同属普通第三方应用 querySchemes 边界',
        quickSurfacePolicy: '大屏与横屏布局已按断点适配；实况窗与多窗分屏待真机验证',
        verificationState: 'pending_real_device_verification',
        verificationLabelZh: '待真机验证'
      },
      {
        deviceFormFactor: 'pc_2in1',
        labelZh: '二合一设备 / 宽屏横屏',
        vpnExtensionSupport: '系统 VPN 扩展与窗口安全区策略需实机核对权限与菜单交互',
        querySchemesPolicy: '受限 querySchemes 接口，不扫描全机已装应用',
        quickSurfacePolicy: '待真机验证窗口缩放、键鼠焦点与通知入口',
        verificationState: 'pending_real_device_verification',
        verificationLabelZh: '待真机验证'
      }
    ];
  }
}
