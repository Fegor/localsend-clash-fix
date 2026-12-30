import 'package:flutter/material.dart';
import 'package:localsend_app/gen/strings.g.dart';
import 'package:localsend_app/pages/debug/debug_page.dart';
import 'package:localsend_app/widget/local_send_logo.dart';
import 'package:localsend_app/widget/responsive_list_view.dart';
import 'package:routerino/routerino.dart';

part 'contributors.dart';

part 'packagers.dart';

part 'translators.dart';

class AboutPage extends StatelessWidget {
  const AboutPage();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(t.aboutPage.title),
      ),
      body: ResponsiveListView(
        padding: const EdgeInsets.symmetric(horizontal: 15),
        children: [
          const SizedBox(height: 20),
          const LocalSendLogo(withText: true),
          Text(
            '© ${DateTime.now().year} Tien Nam Do',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 16),
          Text(t.aboutPage.description.join('\n\n')),
          const SizedBox(height: 20),
          TextButton(
            onPressed: () async {
              await context.push(() => const LicensePage());
            },
            child: const Text('License Notices'),
          ),
          TextButton(
            onPressed: () async {
              await context.push(() => const DebugPage());
            },
            child: const Text('Debugging'),
          ),
          const SizedBox(height: 20),
          Text(
            '${_contributors.length + _packagers.length + _translators.length} open-source contributors',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 50),
        ],
      ),
    );
  }
}
