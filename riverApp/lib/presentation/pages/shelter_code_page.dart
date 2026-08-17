import 'package:flutter/material.dart';

import '../../config/routes.dart';
import '../../config/theme.dart';
import '../../data/local/dao/shelter_dao.dart';
import '../../data/models/shelter.dart';
import '../report_draft.dart';
import '../widgets/step_scaffold.dart';

class ShelterCodePage extends StatefulWidget {
  const ShelterCodePage({super.key});

  @override
  State<ShelterCodePage> createState() => _ShelterCodePageState();
}

class _ShelterCodePageState extends State<ShelterCodePage> {
  String? _selected = ReportDraft.instance.shelterCode;

  Future<void> _openPicker() async {
    final code = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (_) => const _ShelterPickerSheet(),
    );
    if (code == null) return;
    setState(() => _selected = code);
    ReportDraft.instance.shelterCode = code;
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return StepScaffold(
      title: 'Enter Shelter Code',
      onNext: _selected == null
          ? null
          : () => Navigator.pushNamed(context, Routes.tasks),
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text("Please Enter The Shelter's Unique Database ID:",
                style: text.titleLarge),
            const SizedBox(height: 8),
            Text(
              'For example: KUR-001, GOP-002 or CTGP652 — exactly as it '
              'appears in the shelter list. Search by code or school name.',
              style: text.bodyMedium!.copyWith(color: AppColors.inkMuted48),
            ),
            const SizedBox(height: 24),
            InkWell(
              customBorder: const StadiumBorder(),
              onTap: _openPicker,
              child: InputDecorator(
                decoration: pillInputDecoration(
                  hint: 'Select shelter code',
                  suffixIcon: const Icon(Icons.arrow_drop_down,
                      color: AppColors.inkMuted48),
                ),
                isEmpty: _selected == null,
                child: Text(_selected ?? '', style: text.bodyLarge),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ShelterPickerSheet extends StatefulWidget {
  const _ShelterPickerSheet();

  @override
  State<_ShelterPickerSheet> createState() => _ShelterPickerSheetState();
}

class _ShelterPickerSheetState extends State<_ShelterPickerSheet> {
  final _dao = ShelterDao();
  String _query = '';
  List<Shelter> _results = const [];

  @override
  void initState() {
    super.initState();
    _search('');
  }

  Future<void> _search(String query) async {
    _query = query;
    final results = await _dao.search(query);
    if (!mounted || query != _query) return; // drop stale responses
    setState(() => _results = results);
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      // Keep the sheet above the on-screen keyboard.
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.7,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(17),
              child: TextField(
                autofocus: true,
                decoration: pillInputDecoration(
                  hint: 'Search shelter code',
                  prefixIcon: const Icon(Icons.search,
                      size: 20, color: AppColors.inkMuted48),
                ),
                onChanged: _search,
              ),
            ),
            Expanded(
              child: _results.isEmpty
                  ? Center(
                      child: Text('No matching shelters',
                          style: text.bodyMedium!
                              .copyWith(color: AppColors.inkMuted48)),
                    )
                  : ListView.separated(
                      itemCount: _results.length,
                      separatorBuilder: (_, _) => const Divider(),
                      itemBuilder: (context, i) {
                        final shelter = _results[i];
                        return ListTile(
                          title: _HighlightedText(shelter.shelterCode,
                              query: _query, style: text.bodyLarge!),
                          subtitle: shelter.shelterName == null
                              ? null
                              : _HighlightedText(shelter.shelterName!,
                                  query: _query,
                                  style: text.bodyMedium!.copyWith(
                                      color: AppColors.inkMuted48)),
                          onTap: () =>
                              Navigator.pop(context, shelter.shelterCode),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// [text] with the first case-insensitive match of [query] in Action Blue.
class _HighlightedText extends StatelessWidget {
  const _HighlightedText(this.text, {required this.query, required this.style});

  final String text;
  final String query;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final i =
        query.isEmpty ? -1 : text.toLowerCase().indexOf(query.toLowerCase());
    if (i < 0) return Text(text, style: style);
    return Text.rich(
      TextSpan(style: style, children: [
        TextSpan(text: text.substring(0, i)),
        TextSpan(
          text: text.substring(i, i + query.length),
          style: style.copyWith(
              color: AppColors.primary, fontWeight: FontWeight.w600),
        ),
        TextSpan(text: text.substring(i + query.length)),
      ]),
    );
  }
}
