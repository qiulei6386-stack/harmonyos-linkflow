import { UIAbility } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { fileIo } from '@kit.CoreFileKit';
import linkflowNapi from 'liblinkflow_napi.so';
export default class EntryAbility extends UIAbility {
  onWindowStageCreate(stage: window.WindowStage): void {
    stage.loadContent('pages/Index');
    setTimeout(() => {
      const result: string = linkflowNapi.probeCoreLibrary();
      const file = fileIo.openSync(this.context.filesDir + '/lf_fd_diagnostic_original.json',
        fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
      try {
        fileIo.writeSync(file.fd, result);
      } finally {
        fileIo.closeSync(file);
      }
    }, 1200);
  }
}
