import 'package:localsend_app/provider/local_ip_provider.dart';
import 'package:test/test.dart';

void main() {
  group('rankIpAddresses', () {
    test('should only sort list if no primary', () {
      expect(rankIpAddresses(['123.456', '222.1', '321.222'], null), ['123.456', '321.222', '222.1']);
    });

    test('should only take primary', () {
      expect(rankIpAddresses([], '123.123'), ['123.123']);
    });

    test('should sort primary first', () {
      expect(rankIpAddresses(['123.456', '222.1', '321.222'], '123.123'), ['123.123', '123.456', '321.222', '222.1']);
    });

    test('should sort primary first and remove duplicates', () {
      expect(rankIpAddresses(['123.456', '123.123', '222.1', '222.1', '321.222'], '123.123'), ['123.123', '123.456', '321.222', '222.1']);
    });

    test('should prefer private LAN IPv4 over virtual, APIPA, and Clash TUN IPs', () {
      expect(
        rankIpAddresses(
          ['169.254.7.31', '198.18.0.1', '172.22.48.1', '192.168.0.104', '169.254.250.19'],
          null,
        ),
        ['192.168.0.104', '172.22.48.1', '169.254.7.31', '198.18.0.1', '169.254.250.19'],
      );
    });
  });
}
