import localUnitTest from './LocalUnit.test';
import configBackupTest from './ConfigBackup.test';

export default function testsuite() {
  localUnitTest();
  configBackupTest();
}
