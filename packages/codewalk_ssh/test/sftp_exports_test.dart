import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:test/test.dart';

void main() {
  test(
    'SFTP callers can request exclusive creation and inspect status codes',
    () {
      final exclusiveWrite =
          SftpFileOpenMode.create |
          SftpFileOpenMode.exclusive |
          SftpFileOpenMode.write;
      expect(
        exclusiveWrite.flag & SftpFileOpenMode.exclusive.flag,
        SftpFileOpenMode.exclusive.flag,
      );
      final denied = SftpStatusError(SftpStatusCode.permissionDenied, 'denied');
      expect(denied.code, SftpStatusCode.permissionDenied);
      expect(
        SftpAbortError('SFTP channel closed').message,
        'SFTP channel closed',
      );
    },
  );
}
