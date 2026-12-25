import { util } from '@kit.ArkTS';
import type { AppThemeMode } from '../core/AppSettingsStore';
import type { ResolvedAppLocale } from '../core/LocaleManager';
import { ThemeColors } from './ThemeTokens';
import type { ThemePalette } from './ThemeTokens';

export function privacyLabel(locale: ResolvedAppLocale, simplified: string, traditional: string, english: string): string {
  return locale === 'en' ? english : (locale === 'zh-Hant' ? traditional : simplified);
}

export type PrivacyPage = 'none' | 'privacy' | 'rights';

@Component
export struct PrivacyNotice {
  @Prop themeMode: AppThemeMode = 'light';
  @Prop locale: ResolvedAppLocale = 'zh-Hans';
  @Prop warning: string = '';
  @State private declined: boolean = false;
  onAccept: () => void = () => {};
  onExit: () => void = () => {};
  onRead: (page: PrivacyPage) => void = () => {};

  private palette(): ThemePalette {
    return ThemeColors.getPalette(this.themeMode);
  }

  private label(zh: string, tw: string, en: string): string {
    return privacyLabel(this.locale, zh, tw, en);
  }

  @Builder
  private documentLink(name: string, page: PrivacyPage) {
    Row() {
      Text(name).fontSize(16).fontWeight(500).fontColor(this.palette().primaryBlue).layoutWeight(1)
      Text('›').fontSize(24).fontColor(this.palette().primaryBlue)
    }
    .width('100%').constraintSize({ minHeight: 50 }).padding({ left: 16, right: 16, top: 8, bottom: 8 })
    .backgroundColor(this.palette().bgCard).borderRadius(14).accessibilityText(name)
    .onClick(() => this.onRead(page))
  }

  @Builder
  private choice(label: string, action: () => void) {
    Button(label, { type: ButtonType.Normal }).fontSize(16).fontWeight(500)
      .constraintSize({ minHeight: 50 }).width('100%').borderRadius(15)
      .backgroundColor(this.palette().buttonBlue).fontColor(this.palette().textOnAccent)
      .onClick(() => action())
  }

  build() {
    Scroll() {
      Column({ space: 14 }) {
        Image($r('app.media.startIcon')).width(64).height(64).borderRadius(16)
        Text(this.label('欢迎使用 LinkFlow', '歡迎使用 LinkFlow', 'Welcome to LinkFlow'))
          .fontSize(26).fontWeight(700).fontColor(this.palette().textPrimary).width('100%')
        Text(this.label('同意后，LinkFlow 会在本机匹配可用应用，读取已保存的设置，按你的选择检查订阅、监测网络并恢复连接。',
          '同意後，LinkFlow 會在本機比對可用的應用程式、讀取已儲存的設定，依你的選擇檢查訂閱、監測網路並恢復連線。',
          'With your consent, LinkFlow matches apps on this device, loads saved settings and checks subscriptions, monitors the network and reconnects according to your choices.'))
          .fontSize(15).lineHeight(23).fontColor(this.palette().textSecondary).width('100%')
        Text(this.label('连接 VPN 还需系统授权。所选应用的域名、地址和流量可能经过你配置的节点和解析服务。出境易、卓易通里的其他应用也可能共用线路。你可以在设置中撤回同意。',
          '連接 VPN 還需要系統授權。選取的應用程式之網域、位址和流量可能經過你設定的節點和解析服務。容器內的其他應用程式也可能共用線路。可在設定中撤回同意。',
          'VPN access needs separate system approval. Your node and DNS services may receive domains, addresses or traffic. Other apps in a selected container may share its route. You can withdraw consent in Settings.'))
          .fontSize(15).lineHeight(23).fontColor(this.palette().textSecondary).width('100%')
        Text(this.label('「后台保活」默认开启，连接时每 30 分钟向 223.5.5.5 查询 DNS 根密钥，约 15 KB。移除通知后仍会查询，可在设置中关闭保活。',
          '「背景保活」預設開啟，連線時每 30 分鐘向 223.5.5.5 查詢 DNS 根金鑰，約 15 KB。移除通知後仍會查詢，可在設定中關閉保活。',
          'Keep Alive is on by default. While connected, it queries 223.5.5.5 for DNS root keys every 30 minutes (about 15 KB), even without a notification. Turn it off in Settings.'))
          .fontSize(15).lineHeight(23).fontColor(this.palette().textSecondary).width('100%')
        this.documentLink(this.label('隐私政策', '隱私政策（簡體中文）', 'Privacy policy (Chinese)'), 'privacy')
        this.documentLink(this.label('个人信息权利与数据管理', '個人資訊權利與資料管理（簡體中文）',
          'Your data rights (Chinese)'), 'rights')
        if (this.warning.length > 0) {
          Text(this.warning).fontSize(14).fontColor(this.palette().errorRed).width('100%')
        }
        if (this.declined) {
          Text(this.label('已选择不同意。你可以继续阅读说明或退出，应用不会启动联网功能。',
            '已選擇不同意。你可以繼續閱讀說明或退出，應用程式不會啟動連線功能。',
            'You declined. You can still review the documents or exit. Networking stays off.'))
            .fontSize(14).fontColor(this.palette().textSecondary).width('100%')
        }
        this.choice(this.label('同意并继续', '同意並繼續', 'Agree and continue'), () => this.onAccept())
        if (this.declined) {
          this.choice(this.label('退出应用', '退出應用程式', 'Exit LinkFlow'), () => this.onExit())
        } else {
          this.choice(this.label('不同意', '不同意', 'Decline'), () => { this.declined = true; })
        }
        Text('邱磊 · 860332338@qq.com').fontSize(13).fontColor(this.palette().textMuted)
          .copyOption(CopyOptions.LocalDevice)
      }
      .alignItems(HorizontalAlign.Start).width('100%').constraintSize({ maxWidth: 560 })
      .padding({ top: 32, bottom: 32, left: 24, right: 24 })
    }
    .width('100%').height('100%').backgroundColor(this.palette().bgCanvas)
  }
}

// Native text only. Reading either policy never opens a WebView or makes a network request.
@Component
export struct PrivacyDocument {
  @Prop themeMode: AppThemeMode = 'light';
  @Prop locale: ResolvedAppLocale = 'zh-Hans';
  @Prop page: PrivacyPage = 'privacy';
  onClose: () => void = () => {};
  @State private paragraphs: Array<string> = [];

  aboutToAppear(): void {
    try {
      const ctx = this.getUIContext().getHostContext();
      if (ctx !== undefined) {
        const name: string = this.page === 'privacy' ? 'privacy' : 'rights';
        const bytes: Uint8Array = ctx.resourceManager.getRawFileContentSync('privacy/' + name + '.txt');
        this.paragraphs = util.TextDecoder.create('utf-8').decodeToString(bytes).trim().split('\n\n');
      }
    } catch (_err) {
      this.paragraphs = [];
    }
  }

  private palette(): ThemePalette {
    return ThemeColors.getPalette(this.themeMode);
  }

  build() {
    Column() {
      Row() {
        Button(privacyLabel(this.locale, '返回', '返回', 'Back')).height(44).fontSize(16)
          .fontColor(this.palette().primaryBlue).backgroundColor(this.palette().activeBlueBg)
          .onClick(() => this.onClose())
        Text('LinkFlow').fontSize(17).fontWeight(600).margin({ left: 16 }).fontColor(this.palette().textPrimary)
      }.width('100%').constraintSize({ maxWidth: 720 }).padding(14)
      Scroll() {
        Column({ space: 16 }) {
          if (this.paragraphs.length === 0) {
            Text(privacyLabel(this.locale, '读取失败，请重新打开。', '讀取失敗，請重新開啟。', 'Could not load. Please reopen.'))
              .fontColor(this.palette().errorRed)
          }
          ForEach(this.paragraphs, (p: string) => {
            Text(p.startsWith('# ') ? p.substring(2) : (p.startsWith('## ') ? p.substring(3) : p))
              .width('100%').fontSize(p.startsWith('# ') ? 23 : (p.startsWith('## ') ? 18 : 15))
              .fontWeight(p.startsWith('#') ? 600 : 400)
              .lineHeight(p.startsWith('#') ? 30 : 24)
              .fontColor(p.startsWith('#') ? this.palette().textPrimary : this.palette().textSecondary)
              .copyOption(CopyOptions.LocalDevice)
          })
          Text('https://qiulei6386-stack.github.io/harmonyos-linkflow/' + this.page + '.html')
            .fontSize(14).fontColor(this.palette().primaryBlue).copyOption(CopyOptions.LocalDevice).width('100%')
        }.width('100%').constraintSize({ maxWidth: 720 }).padding({ left: 20, right: 20, bottom: 36 })
      }.layoutWeight(1).width('100%')
    }.width('100%').height('100%').backgroundColor(this.palette().bgCanvas)
  }
}
