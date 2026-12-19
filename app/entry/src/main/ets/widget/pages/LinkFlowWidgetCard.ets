const widgetLocalStorage: LocalStorage = new LocalStorage();

@Entry(widgetLocalStorage)
@Component
struct LinkFlowWidgetCard {
  @LocalStorageProp('title') title: string = 'LinkFlow';
  @LocalStorageProp('statusText') statusText: string = '未连接';
  @LocalStorageProp('scopeSummary') scopeSummary: string = '已选择，连接后生效';
  @LocalStorageProp('durationText') durationText: string = '--:--:--';
  @LocalStorageProp('primaryAction') primaryAction: string = 'connect';
  @LocalStorageProp('primaryActionLabel') primaryActionLabel: string = '连接';
  @LocalStorageProp('isConnected') isConnected: boolean = false;
  @LocalStorageProp('isVerifying') isVerifying: boolean = false;
  @LocalStorageProp('isDark') isDark: boolean = true;

  private cardBg(): string {
    return this.isDark ? '#121821' : '#FFFFFF';
  }

  private cardBorder(): string {
    return this.isDark ? '#243041' : '#DDE4EE';
  }

  private primaryText(): string {
    return this.isDark ? '#F3F7FD' : '#101828';
  }

  private secondaryText(): string {
    return this.isDark ? '#98A8BD' : '#526074';
  }

  private dotColor(): string {
    if (this.isVerifying) {
      return '#F59E0B';
    }
    if (this.isConnected) {
      return '#10B981';
    }
    return this.isDark ? '#64748B' : '#94A3B8';
  }

  private actionBg(): string {
    if (this.isConnected) {
      return this.isDark ? '#1E293B' : '#EEF2F7';
    }
    return '#2563EB';
  }

  private actionFg(): string {
    if (this.isConnected) {
      return this.isDark ? '#E2E8F0' : '#1E293B';
    }
    return '#FFFFFF';
  }

  private openRouterAction(actionName: string): void {
    postCardAction(this, {
      action: 'router',
      abilityName: 'EntryAbility',
      params: {
        linkflowWidgetAction: actionName
      }
    });
  }

  private triggerRefreshMessage(): void {
    postCardAction(this, {
      action: 'message',
      params: {
        event: 'refresh_status'
      }
    });
  }

  build() {
    Column({ space: 8 }) {
      Row() {
        Row({ space: 6 }) {
          Circle({ width: 8, height: 8 })
            .fill(this.dotColor())
          Text(this.title)
            .fontSize(13)
            .fontWeight(700)
            .fontColor(this.primaryText())
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .layoutWeight(1)

        Text(this.isConnected ? this.durationText : '')
          .fontSize(11)
          .fontWeight(600)
          .fontColor(this.secondaryText())
          .maxLines(1)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Column({ space: 3 }) {
        Text(this.statusText)
          .fontSize(16)
          .fontWeight(700)
          .fontColor(this.primaryText())
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.scopeSummary)
          .fontSize(11)
          .fontColor(this.secondaryText())
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .onClick(() => {
        this.openRouterAction('open_app');
      })

      Row({ space: 6 }) {
        Button(this.primaryActionLabel)
          .type(ButtonType.Capsule)
          .height(32)
          .fontSize(12)
          .fontWeight(600)
          .fontColor(this.actionFg())
          .backgroundColor(this.actionBg())
          .layoutWeight(1)
          .onClick(() => {
            this.openRouterAction(this.primaryAction);
          })

        Button('↻')
          .type(ButtonType.Circle)
          .width(32)
          .height(32)
          .fontSize(13)
          .fontWeight(600)
          .fontColor(this.secondaryText())
          .backgroundColor(this.isDark ? '#1B2432' : '#F1F5F9')
          .onClick(() => {
            this.triggerRefreshMessage();
          })
      }
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .padding(12)
    .backgroundColor(this.cardBg())
    .border({ width: 1, color: this.cardBorder() })
    .borderRadius(16)
  }
}
