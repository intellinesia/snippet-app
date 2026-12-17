import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/mobile_kit.dart';
import 'package:snippet/screens/mobile_home/collapsing_root.dart';

int _mounts = 0;

class _List extends StatefulWidget {
  const _List();
  @override
  State<_List> createState() => _ListState();
}

class _ListState extends State<_List> {
  @override
  void initState() {
    super.initState();
    _mounts++;
  }

  @override
  Widget build(BuildContext context) => ListView(primary: true, children: [
        for (var i = 0; i < 80; i++)
          SizedBox(height: 48, child: Text('row $i')),
      ]);
}

class _Host extends StatefulWidget {
  const _Host();
  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  bool searching = false;
  final q = TextEditingController();
  void setSearching(bool v) => setState(() => searching = v);

  @override
  Widget build(BuildContext context) => CollapsingRoot(
        title: 'Artifacts',
        searchBar: searching
            ? MkSearchBar(
                controller: q,
                hint: 'Search',
                onChanged: (_) {},
                onClose: () => setState(() => searching = false))
            : null,
        child: const _List(),
      );
}

void main() {
  // Search swaps the header around the list; the list itself must survive.
  testWidgets('search open and close keep the list mounted and in place',
      (t) async {
    _mounts = 0;
    await t.pumpWidget(const MaterialApp(home: Scaffold(body: _Host())));
    await t.drag(find.byType(ListView), const Offset(0, -900));
    await t.pumpAndSettle();
    final before = t.getTopLeft(find.text('row 20')).dy;
    final host = t.state<_HostState>(find.byType(_Host));

    host.setSearching(true);
    await t.pumpAndSettle();
    expect(find.text('row 0'), findsOneWidget, reason: 'opens at the top');
    host.setSearching(false);
    await t.pumpAndSettle();

    expect(_mounts, 1);
    expect(t.getTopLeft(find.text('row 20')).dy, before);
  });
}
