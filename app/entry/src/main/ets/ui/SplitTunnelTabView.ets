import { SplitTunnelMode } from '../common/ProbeModels';
import type { PresetCategoryId, PresetCategoryMeta } from '../common/PresetCatalog';
import type { EffectiveSplitResolution, SplitAppItem } from '../core/SplitTunnelStore';
import { ClientFormatters, ThemeColors } from './ThemeTokens';

@Component
export struct SplitTunnelTabView {
  @Prop splitMode: SplitTunnelMode = SplitTunnelMode.ALLOW_LIST;
  @Prop categories: Array<PresetCategoryMeta> = [];
  @Prop allApps: Array<SplitAppItem> = [];
  @Prop resolution: EffectiveSplitResolution = {
    valid: true,
    mode: SplitTunnelMode.ALLOW_LIST,
    trustedApplications: ['com.huawei.hmos.browser'],
    blockedApplications: [],
    isExpandedBeyondConservativeDefault: false,
    scopeExpansionConfirmed: false,
    requiresScopeConfirmation: false,
    summaryText: '仅所选应用 · 华为系统浏览器',
    errorCode: '',
    errorMessage: ''
  };
  @Prop feedbackMessage: string = '';
  @Prop feedbackIsError: boolean = false;

  onSelectMode: (mode: SplitTunnelMode) => void = () => {};
  onConfirmScopeExpansion: () => void = () => {};
  onResetConservativeDefault: () => void = () => {};
  onToggleCategory: (categoryId: PresetCategoryId, enable: boolean) => void = () => {};
  onToggleApp: (bundleName: string) => void = () => {};
  onToggleFavorite: (itemId: string) => void = () => {};
  onSetPresetBundle: (entryId: string, bundleName: string) => void = () => {};
  onAddManualApp: (bundleName: string, displayName: string) => void = () => {};
  onRemoveManualApp: (itemId: string) => void = () => {};

  @State private activeSubTab: 'preset' | 'manual' = 'preset';
  @State private searchQuery: string = '';
  @State private favoritesOnly: boolean = false;
  @State private expandedCategory: string = 'browser';
  @State private editingPresetId: string = '';
  @State private editingBundleDraft: string = '';
  @State private manualBundleInput: string = '';
  @State private manualNameInput: string = '';

  private appsInCategory(catId: PresetCategoryId): Array<SplitAppItem> {
    const q: string = this.searchQuery.trim().toLowerCase();
    const out: Array<SplitAppItem> = [];
    for (let i = 0; i < this.allApps.length; i++) {
      const a: SplitAppItem = this.allApps[i];
      if (a.category !== catId) {
        continue;
      }
      if (this.favoritesOnly && !a.isFavorite) {
        continue;
      }
      if (q.length > 0 && a.displayName.toLowerCase().indexOf(q) < 0 && a.bundleName.toLowerCase().indexOf(q) < 0) {
        continue;
      }
      out.push(a);
    }
    return out;
  }

  private manualAppsFiltered(): Array<SplitAppItem> {
    const q: string = this.searchQuery.trim().toLowerCase();
    const out: Array<SplitAppItem> = [];
    for (let i = 0; i < this.allApps.length; i++) {
      const a: SplitAppItem = this.allApps[i];
      if (!a.isManual) {
        continue;
      }
      if (this.favoritesOnly && !a.isFavorite) {
        continue;
      }
      if (q.length > 0 && a.displayName.toLowerCase().indexOf(q) < 0 && a.bundleName.toLowerCase().indexOf(q) < 0) {
        continue;
      }
      out.push(a);
    }
    return out;
  }

  private isCategorySelected(catId: PresetCategoryId): boolean {
    let anySelected: boolean = false;
    for (let i = 0; i < this.allApps.length; i++) {
      const a: SplitAppItem = this.allApps[i];
      if (a.category === catId && a.bundleName.length > 0 && a.selected) {
        anySelected = true;
      }
    }
    return anySelected;
  }

  private categoryBadgeText(catId: PresetCategoryId): string {
    switch (catId) {
      case 'ai_tools':
        return 'AI';
      case 'browser':
        return '网';
      case 'mail':
        return '邮';
      case 'maps':
        return '图';
      case 'video':
        return '视';
      case 'messaging':
        return '讯';
      default:
        return '用';
    }
  }

  private categoryBadgeColor(catId: PresetCategoryId): string {
    switch (catId) {
      case 'ai_tools':
        return '#7C3AED';
      case 'browser':
        return '#2563EB';
      case 'mail':
        return '#1D4ED8';
      case 'maps':
        return '#16A34A';
      case 'video':
        return '#DC2626';
      case 'messaging':
        return '#0284C7';
      default:
        return ThemeColors.PRIMARY_BLUE;
    }
  }

  @Builder
  private buildModeSelectorPill(label: string, target: SplitTunnelMode) {
    Text(label)
      .fontSize(12)
      .fontWeight(this.splitMode === target ? 600 : FontWeight.Normal)
      .fontColor(this.splitMode === target ? ThemeColors.TEXT_PRIMARY : ThemeColors.TEXT_MUTED)
      .textAlign(TextAlign.Center)
      .padding({ top: 8, bottom: 8 })
      .backgroundColor(this.splitMode === target ? ThemeColors.BUTTON_BLUE : ThemeColors.BG_CARD)
      .border({ width: 1, color: this.splitMode === target ? ThemeColors.PRIMARY_BLUE : ThemeColors.BORDER_SUBTLE })
      .borderRadius(10)
      .layoutWeight(1)
      .onClick(() => {
        if (this.splitMode !== target) {
          this.onSelectMode(target);
        }
      })
  }

  build() {
    Column() {
      // Header
      Row() {
        Text('应用分流')
          .fontSize(20)
          .fontWeight(FontWeight.Bold)
          .fontColor(ThemeColors.TEXT_PRIMARY)
          .layoutWeight(1)
        Text(ClientFormatters.splitModeLabel(this.splitMode))
          .fontSize(11)
          .fontColor(ThemeColors.GLOW_BLUE)
          .padding({ left: 10, right: 10, top: 4, bottom: 4 })
          .backgroundColor(ThemeColors.ACTIVE_BLUE_BG)
          .borderRadius(10)
      }
      .width('100%')
      .padding({ left: 18, right: 18, top: 14, bottom: 10 })

      // 3 Split-Tunnel Modes
      Row({ space: 8 }) {
        this.buildModeSelectorPill('仅所选', SplitTunnelMode.ALLOW_LIST)
        this.buildModeSelectorPill('绕过所选', SplitTunnelMode.BYPASS_LIST)
        this.buildModeSelectorPill('全量模式', SplitTunnelMode.ALL_APPS)
      }
      .width('100%')
      .padding({ left: 18, right: 18, bottom: 10 })

      // Segmented Tabs matching design: 预设应用 | 手动添加
      Row() {
        Column({ space: 6 }) {
          Text('预设应用')
            .fontSize(14)
            .fontWeight(this.activeSubTab === 'preset' ? 600 : FontWeight.Normal)
            .fontColor(this.activeSubTab === 'preset' ? ThemeColors.GLOW_BLUE : ThemeColors.TEXT_MUTED)
          Column()
            .width('70%')
            .height(2)
            .backgroundColor(this.activeSubTab === 'preset' ? ThemeColors.PRIMARY_BLUE : Color.Transparent)
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Center)
        .onClick(() => {
          this.activeSubTab = 'preset';
        })

        Column({ space: 6 }) {
          Text('手动添加')
            .fontSize(14)
            .fontWeight(this.activeSubTab === 'manual' ? 600 : FontWeight.Normal)
            .fontColor(this.activeSubTab === 'manual' ? ThemeColors.GLOW_BLUE : ThemeColors.TEXT_MUTED)
          Column()
            .width('70%')
            .height(2)
            .backgroundColor(this.activeSubTab === 'manual' ? ThemeColors.PRIMARY_BLUE : Color.Transparent)
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Center)
        .onClick(() => {
          this.activeSubTab = 'manual';
        })
      }
      .width('100%')
      .padding({ left: 18, right: 18, bottom: 8 })

      // Search & Favorites Filter
      Row({ space: 8 }) {
        TextInput({ placeholder: '搜索应用分类或鸿蒙 bundleName', text: this.searchQuery })
          .height(38)
          .fontSize(12)
          .fontColor(ThemeColors.TEXT_PRIMARY)
          .placeholderColor(ThemeColors.TEXT_HINT)
          .backgroundColor(ThemeColors.BG_ELEVATED)
          .border({ width: 1, color: ThemeColors.BORDER_SUBTLE })
          .borderRadius(10)
          .layoutWeight(1)
          .onChange((v: string) => {
            this.searchQuery = v;
          })

        Button(this.favoritesOnly ? '★ 已收藏' : '☆ 收藏')
          .height(38)
          .fontSize(12)
          .fontColor(this.favoritesOnly ? ThemeColors.WARN_AMBER : ThemeColors.TEXT_SECONDARY)
          .backgroundColor(this.favoritesOnly ? ThemeColors.WARN_BG : ThemeColors.BG_ELEVATED)
          .border({ width: 1, color: this.favoritesOnly ? ThemeColors.WARN_AMBER : ThemeColors.BORDER_SUBTLE })
          .borderRadius(10)
          .onClick(() => {
            this.favoritesOnly = !this.favoritesOnly;
          })
      }
      .width('100%')
      .padding({ left: 18, right: 18, bottom: 10 })

      Scroll() {
        Column({ space: 10 }) {
          // Scope Expansion Explicit Confirmation Card
          if (this.resolution.requiresScopeConfirmation) {
            Column({ space: 8 }) {
              Text('需确认扩大分流范围')
                .fontSize(13)
                .fontWeight(600)
                .fontColor(ThemeColors.WARN_AMBER)
                .width('100%')
              Text(`当前范围已超出默认“仅华为系统浏览器”（${this.resolution.summaryText}）。为防止非预期流量接管，请明确确认后方可发起连接。`)
                .fontSize(12)
                .fontColor(ThemeColors.TEXT_SECONDARY)
                .width('100%')
              Row({ space: 8 }) {
                Button('确认授权此范围')
                  .height(34).fontSize(12).fontWeight(600).fontColor(ThemeColors.TEXT_PRIMARY)
                  .backgroundColor(ThemeColors.BUTTON_BLUE).borderRadius(8).layoutWeight(1)
                  .onClick(() => {
                    this.onConfirmScopeExpansion();
                  })
                Button('恢复仅系统浏览器')
                  .height(34).fontSize(12).fontColor(ThemeColors.TEXT_SECONDARY)
                  .backgroundColor(ThemeColors.BG_ELEVATED).borderRadius(8).layoutWeight(1)
                  .onClick(() => {
                    this.onResetConservativeDefault();
                  })
              }
              .width('100%')
            }
            .width('100%')
            .padding(12)
            .backgroundColor(ThemeColors.WARN_BG)
            .border({ width: 1, color: ThemeColors.WARN_AMBER })
            .borderRadius(12)
          } else if (!this.resolution.valid && this.resolution.errorMessage.length > 0) {
            Column({ space: 6 }) {
              Text('分流校验未通过（已阻止连接）')
                .fontSize(13).fontWeight(600).fontColor(ThemeColors.ERROR_RED).width('100%')
              Text(this.resolution.errorMessage)
                .fontSize(12).fontColor(ThemeColors.TEXT_SECONDARY).width('100%')
              Button('恢复默认（仅华为系统浏览器）')
                .height(32).fontSize(12).fontColor(ThemeColors.TEXT_PRIMARY)
                .backgroundColor(ThemeColors.BUTTON_BLUE).borderRadius(8)
                .onClick(() => {
                  this.onResetConservativeDefault();
                })
            }
            .width('100%')
            .padding(12)
            .backgroundColor(ThemeColors.ERROR_BG)
            .border({ width: 1, color: ThemeColors.ERROR_RED })
            .borderRadius(12)
          }

          if (this.feedbackMessage.length > 0) {
            Text(this.feedbackMessage)
              .fontSize(12)
              .fontColor(this.feedbackIsError ? ThemeColors.WARN_AMBER : ThemeColors.SUCCESS_GREEN)
              .width('100%')
              .padding(10)
              .backgroundColor(this.feedbackIsError ? ThemeColors.WARN_BG : ThemeColors.SUCCESS_BG)
              .borderRadius(10)
          }

          if (this.splitMode === SplitTunnelMode.ALL_APPS) {
            Column({ space: 6 }) {
              Text('全量模式已选择')
                .fontSize(14).fontWeight(600).fontColor(ThemeColors.TEXT_PRIMARY).width('100%')
              Text('系统默认路由将覆盖设备全部第三方应用流量（LinkFlow 自身出站由系统逐套接字保护防止回环）。如需精确控制特定应用，请切换至“仅所选”或“绕过所选”。')
                .fontSize(12).fontColor(ThemeColors.TEXT_MUTED).width('100%')
            }
            .width('100%')
            .padding(14)
            .backgroundColor(ThemeColors.ACTIVE_BLUE_BG)
            .border({ width: 1, color: ThemeColors.PRIMARY_BLUE })
            .borderRadius(14)
          } else if (this.activeSubTab === 'preset') {
            // 6 Preset Categories matching design
            ForEach(this.categories, (cat: PresetCategoryMeta) => {
              Column({ space: 8 }) {
                Row({ space: 12 }) {
                  Text(this.categoryBadgeText(cat.id))
                    .width(36)
                    .height(36)
                    .fontSize(13)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(ThemeColors.TEXT_PRIMARY)
                    .textAlign(TextAlign.Center)
                    .backgroundColor(this.categoryBadgeColor(cat.id))
                    .borderRadius(10)

                  Column({ space: 2 }) {
                    Text(cat.titleZh)
                      .fontSize(14)
                      .fontWeight(600)
                      .fontColor(ThemeColors.TEXT_PRIMARY)
                    Text(cat.subtitleZh)
                      .fontSize(11)
                      .fontColor(ThemeColors.TEXT_MUTED)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)
                  .onClick(() => {
                    this.expandedCategory = this.expandedCategory === cat.id ? '' : cat.id;
                  })

                  Toggle({ type: ToggleType.Switch, isOn: this.isCategorySelected(cat.id) })
                    .selectedColor(ThemeColors.PRIMARY_BLUE)
                    .onChange((isOn: boolean) => {
                      if (isOn !== this.isCategorySelected(cat.id)) {
                        this.onToggleCategory(cat.id, isOn);
                      }
                    })
                }
                .width('100%')

                // Expandable per-app list under this category
                if (this.expandedCategory === cat.id || this.searchQuery.trim().length > 0 || this.favoritesOnly) {
                  ForEach(this.appsInCategory(cat.id), (app: SplitAppItem) => {
                    Column({ space: 6 }) {
                      Row({ space: 8 }) {
                        Text(app.isFavorite ? '★' : '☆')
                          .fontSize(16)
                          .fontColor(app.isFavorite ? ThemeColors.WARN_AMBER : ThemeColors.TEXT_HINT)
                          .onClick(() => {
                            this.onToggleFavorite(app.id);
                          })

                        Column({ space: 2 }) {
                          Row({ space: 6 }) {
                            Text(app.displayName)
                              .fontSize(13)
                              .fontWeight(FontWeight.Medium)
                              .fontColor(ThemeColors.TEXT_PRIMARY)
                            Text(app.verificationStatus === 'device_verified' ? '真机已验证' : '未验证')
                              .fontSize(9)
                              .fontColor(app.verificationStatus === 'device_verified'
                                ? ThemeColors.SUCCESS_GREEN
                                : ThemeColors.WARN_AMBER)
                              .padding({ left: 5, right: 5, top: 1, bottom: 1 })
                              .backgroundColor(app.verificationStatus === 'device_verified'
                                ? ThemeColors.SUCCESS_BG
                                : ThemeColors.WARN_BG)
                              .borderRadius(4)
                          }
                          Text(app.bundleName.length > 0 ? app.bundleName : '未填入鸿蒙 bundleName（未核实前不下发）')
                            .fontSize(11)
                            .fontColor(app.bundleName.length > 0 ? ThemeColors.TEXT_MUTED : ThemeColors.TEXT_HINT)
                        }
                        .alignItems(HorizontalAlign.Start)
                        .layoutWeight(1)

                        if (app.bundleName.length > 0) {
                          Toggle({ type: ToggleType.Switch, isOn: app.selected })
                            .selectedColor(ThemeColors.PRIMARY_BLUE)
                            .onChange((isOn: boolean) => {
                              if (isOn !== app.selected) {
                                this.onToggleApp(app.bundleName);
                              }
                            })
                        } else {
                          Button('填标识')
                            .height(28)
                            .fontSize(11)
                            .fontColor(ThemeColors.GLOW_BLUE)
                            .backgroundColor(ThemeColors.ACTIVE_BLUE_BG)
                            .borderRadius(6)
                            .onClick(() => {
                              this.editingPresetId = app.id;
                              this.editingBundleDraft = app.bundleName;
                            })
                        }
                      }
                      .width('100%')

                      if (this.editingPresetId === app.id) {
                        Row({ space: 6 }) {
                          TextInput({ placeholder: '输入真实鸿蒙 bundleName', text: this.editingBundleDraft })
                            .height(34).fontSize(11).fontColor(ThemeColors.TEXT_PRIMARY)
                            .placeholderColor(ThemeColors.TEXT_HINT).backgroundColor(ThemeColors.BG_CANVAS)
                            .border({ width: 1, color: ThemeColors.PRIMARY_BLUE }).borderRadius(8).layoutWeight(1)
                            .onChange((v: string) => { this.editingBundleDraft = v; })
                          Button('保存')
                            .height(34).fontSize(11).fontColor(ThemeColors.TEXT_PRIMARY)
                            .backgroundColor(ThemeColors.BUTTON_BLUE).borderRadius(8)
                            .onClick(() => {
                              this.onSetPresetBundle(app.id, this.editingBundleDraft);
                              this.editingPresetId = '';
                            })
                          Button('取消')
                            .height(34).fontSize(11).fontColor(ThemeColors.TEXT_MUTED)
                            .backgroundColor(ThemeColors.BG_ELEVATED).borderRadius(8)
                            .onClick(() => { this.editingPresetId = ''; })
                        }
                        .width('100%')
                      }
                    }
                    .width('100%')
                    .padding({ left: 10, right: 10, top: 8, bottom: 8 })
                    .backgroundColor(ThemeColors.BG_CANVAS)
                    .borderRadius(10)
                  }, (app: SplitAppItem) => `${app.id}_${app.bundleName}_${app.selected}_${app.isFavorite}`)
                }
              }
              .width('100%')
              .padding(14)
              .backgroundColor(ThemeColors.BG_CARD)
              .border({ width: 1, color: ThemeColors.BORDER_SUBTLE })
              .borderRadius(14)
            }, (cat: PresetCategoryMeta) => `${cat.id}_${this.expandedCategory === cat.id}`)
          } else {
            // Manual Bundle Add View
            Column({ space: 10 }) {
              Text('手动添加鸿蒙应用标识（bundleName）')
                .fontSize(14).fontWeight(600).fontColor(ThemeColors.TEXT_PRIMARY).width('100%')
              Text('所有手动条目均显式标注“未验证”，请填写 HarmonyOS 真实 bundleName（切勿套用 Android 包名）。')
                .fontSize(11).fontColor(ThemeColors.TEXT_MUTED).width('100%')

              TextInput({ placeholder: '例如：com.huawei.hmos.browser', text: this.manualBundleInput })
                .height(40).fontSize(13).fontColor(ThemeColors.TEXT_PRIMARY).placeholderColor(ThemeColors.TEXT_HINT)
                .backgroundColor(ThemeColors.BG_CANVAS).border({ width: 1, color: ThemeColors.BORDER_SUBTLE }).borderRadius(10)
                .onChange((v: string) => { this.manualBundleInput = v; })

              TextInput({ placeholder: '应用备注名称（可选）', text: this.manualNameInput })
                .height(40).fontSize(13).fontColor(ThemeColors.TEXT_PRIMARY).placeholderColor(ThemeColors.TEXT_HINT)
                .backgroundColor(ThemeColors.BG_CANVAS).border({ width: 1, color: ThemeColors.BORDER_SUBTLE }).borderRadius(10)
                .onChange((v: string) => { this.manualNameInput = v; })

              Button('+ 添加并加入当前分流列表')
                .width('100%').height(40).fontSize(13).fontWeight(600)
                .fontColor(ThemeColors.TEXT_PRIMARY).backgroundColor(ThemeColors.BUTTON_BLUE).borderRadius(10)
                .onClick(() => {
                  this.onAddManualApp(this.manualBundleInput, this.manualNameInput);
                  this.manualBundleInput = '';
                  this.manualNameInput = '';
                })
            }
            .width('100%')
            .padding(14)
            .backgroundColor(ThemeColors.BG_CARD)
            .border({ width: 1, color: ThemeColors.BORDER_SUBTLE })
            .borderRadius(14)

            if (this.manualAppsFiltered().length === 0) {
              Text('尚未手动添加应用标识')
                .fontSize(12).fontColor(ThemeColors.TEXT_HINT)
                .padding(16).width('100%').textAlign(TextAlign.Center)
            } else {
              ForEach(this.manualAppsFiltered(), (m: SplitAppItem) => {
                Row({ space: 8 }) {
                  Text(m.isFavorite ? '★' : '☆')
                    .fontSize(16)
                    .fontColor(m.isFavorite ? ThemeColors.WARN_AMBER : ThemeColors.TEXT_HINT)
                    .onClick(() => { this.onToggleFavorite(m.id); })
                  Column({ space: 2 }) {
                    Row({ space: 6 }) {
                      Text(m.displayName)
                        .fontSize(13).fontWeight(600).fontColor(ThemeColors.TEXT_PRIMARY)
                      Text('未验证')
                        .fontSize(9).fontColor(ThemeColors.WARN_AMBER)
                        .padding({ left: 5, right: 5, top: 1, bottom: 1 })
                        .backgroundColor(ThemeColors.WARN_BG).borderRadius(4)
                    }
                    Text(m.bundleName).fontSize(11).fontColor(ThemeColors.TEXT_MUTED)
                  }
                  .alignItems(HorizontalAlign.Start).layoutWeight(1)

                  Toggle({ type: ToggleType.Switch, isOn: m.selected })
                    .selectedColor(ThemeColors.PRIMARY_BLUE)
                    .onChange((isOn: boolean) => {
                      if (isOn !== m.selected) {
                        this.onToggleApp(m.bundleName);
                      }
                    })
                  Button('删')
                    .height(28).fontSize(11).fontColor(ThemeColors.ERROR_RED)
                    .backgroundColor(ThemeColors.ERROR_BG).borderRadius(6)
                    .onClick(() => { this.onRemoveManualApp(m.id); })
                }
                .width('100%')
                .padding(12)
                .backgroundColor(ThemeColors.BG_CARD)
                .border({ width: 1, color: ThemeColors.BORDER_SUBTLE })
                .borderRadius(12)
              }, (m: SplitAppItem) => `${m.id}_${m.selected}_${m.isFavorite}`)
            }
          }

          // Public API Compliance Boundary Disclosure
          Text('说明：HarmonyOS 面向普通第三方应用不提供枚举设备全部已安装应用列表的特权权限。LinkFlow 严格基于系统公开的 VpnConfig 应用分流接口（trustedApplications / blockedApplications），单次上限 256 个应用；仅所选白名单无效或为空时将拒绝连接，绝不静默转为全量代理。')
            .fontSize(11)
            .fontColor(ThemeColors.TEXT_HINT)
            .width('100%')
            .padding(12)
            .backgroundColor(ThemeColors.BG_CARD)
            .border({ width: 1, color: ThemeColors.BORDER_SUBTLE })
            .borderRadius(12)
        }
        .width('100%')
        .padding({ left: 18, right: 18, bottom: 20 })
      }
      .layoutWeight(1)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(ThemeColors.BG_CANVAS)
  }
}
