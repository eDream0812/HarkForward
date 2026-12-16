import localUnitTest from './LocalUnit.test';
import configBackupTest from './ConfigBackup.test';
import barkMessageParamsTest from './BarkMessageParams.test';

export default function testsuite() {
  localUnitTest();
  configBackupTest();
  barkMessageParamsTest();
}
