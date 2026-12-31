import 'package:material_ui/material_ui.dart';
import 'package:nop/nop.dart';

class LegacyPage extends StatelessWidget {
  const LegacyPage({super.key, @Param() required this.id});

  final String id;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Legacy redirect')),
      body: Center(
        child: Text('/legacy/$id should redirect to /detail/old-$id'),
      ),
    );
  }
}
