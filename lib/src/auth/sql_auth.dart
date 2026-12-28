/// SQL Server credentials for the LOGIN7 packet.
///
/// [Login7] obfuscates the password bytes as specified in ms-tds §2.2.6.3.
class SqlAuth {
  final String username;
  final String password;

  const SqlAuth({required this.username, required this.password});
}
