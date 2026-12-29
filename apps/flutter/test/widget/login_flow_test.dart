import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkstow/app.dart';
import 'package:linkstow/core/error/failure.dart';
import 'package:linkstow/features/auth/auth_providers.dart';
import 'package:linkstow/features/auth/domain/entities/server_info.dart';
import 'package:linkstow/features/bookmarks/bookmarks_providers.dart';
import 'package:material_ui/material_ui.dart';

import '../unit/auth/fake_auth_repository.dart';
import '../unit/bookmarks/fakes.dart';
import '../unit/settings/fakes.dart';

void main() {
  late FakeAuthRepository repo;

  Future<void> pumpApp(WidgetTester tester) async {
    // A phone-sized screen (iPhone 15), so the whole form is on-screen.
    tester.view.physicalSize = const Size(1179, 2556);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authRepositoryProvider.overrideWithValue(repo),
          bookmarksRepositoryProvider.overrideWithValue(
            FakeBookmarksRepository(items: {'all': [link('a')]}),
          ),
          homePreferencesProvider.overrideWithValue(InMemoryHomePreferences()),
          ...settingsOverrides(),
        ],
        child: const App(),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder field(String hint) => find.widgetWithText(TextField, hint);

  /// The server address field (it starts out holding the Cloud address).
  Finder address() => find.byType(TextField).first;

  FilledButton signInButton(WidgetTester tester) =>
      tester.widget<FilledButton>(find.byType(FilledButton));

  Iterable<bool> autofillFinishes(WidgetTester tester) => tester
      .testTextInput
      .log
      .where((call) => call.method == 'TextInput.finishAutofillContext')
      .map((call) => call.arguments as bool);

  setUp(() => repo = FakeAuthRepository());

  testWidgets('signed-out users land on the login screen', (tester) async {
    await pumpApp(tester);
    expect(find.text('Sign in to your Karakeep server'), findsOneWidget);
    expect(signInButton(tester).onPressed, isNull);
  });

  testWidgets('a saved login fills both fields and waits for Sign in', (
    tester,
  ) async {
    await pumpApp(tester);
    await tester.enterText(address(), 'keep.example.com');
    await tester.tap(find.byTooltip('Use saved login'));
    await tester.pumpAndSettle();

    final input = tester.testTextInput;
    expect(
      input.log.map((call) => call.method),
      contains('TextInput.requestAutofill'),
    );
    final fields = input.setClientArgs!['fields'] as List<dynamic>;
    expect(fields, hasLength(2));
    final username = fields.first['autofill'];
    final password = fields.last['autofill'];
    expect(username['hints'], [AutofillHints.username, AutofillHints.email]);
    expect(password['hints'], [AutofillHints.password]);

    // Deliver the same paired update a platform password manager sends.
    const email = 'ada@example.com';
    const secret = 'saved password';
    const channel = SystemChannels.textInput;
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(
        MethodCall('TextInputClient.updateEditingStateWithTag', [
          0,
          {
            username['uniqueIdentifier']: const TextEditingValue(text: email)
                .toJSON(),
            password['uniqueIdentifier']: const TextEditingValue(text: secret)
                .toJSON(),
          },
        ]),
      ),
      (_) {},
    );
    await tester.pump();
    expect(
      tester.widget<TextField>(address()).controller!.text,
      'keep.example.com',
    );
    expect(signInButton(tester).onPressed, isNotNull);
    expect(repo.passwordSignIns, isEmpty);
    expect(autofillFinishes(tester), isEmpty);

    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    expect(repo.passwordSignIns.single, (email: email, password: secret));
    expect(autofillFinishes(tester).where((save) => save), hasLength(1));
  }, variant: TargetPlatformVariant.mobile());

  testWidgets(
    'the key hides a revealed password and requests suggestions again',
    (tester) async {
      await pumpApp(tester);
      await tester.tap(field('you@example.com'));
      await tester.pump();
      await tester.tap(find.byTooltip('Show password'));
      await tester.pump();
      final visible = tester.widget<TextField>(field('Required'));
      expect(visible.obscureText, isFalse);
      expect(visible.enableSuggestions, isFalse);
      expect(visible.enableIMEPersonalizedLearning, isFalse);
      expect(visible.enableInlinePrediction, isFalse);

      tester.testTextInput.log.clear();
      await tester.tap(find.byTooltip('Use saved login'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field('Required')).obscureText, isTrue);
      expect(
        tester.testTextInput.log.map((call) => call.method),
        contains('TextInput.requestAutofill'),
      );
    },
  );

  testWidgets('failed passwords are never offered for saving', (tester) async {
    repo.signInFailure = const UnauthorizedFailure('Wrong password.');
    await pumpApp(tester);
    await tester.enterText(field('you@example.com'), 'ada@example.com');
    await tester.enterText(field('Required'), 'wrong');
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await tester.pumpAndSettle();
    expect(find.text('Wrong password.'), findsOneWidget);
    expect(autofillFinishes(tester), isEmpty);

    repo.signInFailure = null;
    await tester.enterText(field('Required'), 'correct');
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await tester.pumpAndSettle();
    expect(autofillFinishes(tester).where((save) => save), hasLength(1));
  });

  testWidgets('edits after submission are never offered for saving', (
    tester,
  ) async {
    repo.passwordSignInGate = Completer();
    await pumpApp(tester);
    await tester.enterText(field('you@example.com'), 'ada@example.com');
    await tester.enterText(field('Required'), 'submitted');
    await tester.pump();
    await tester.tap(find.byType(FilledButton));
    await tester.pump();
    expect(repo.passwordSignIns.single.password, 'submitted');
    expect(autofillFinishes(tester), isEmpty);

    await tester.enterText(field('Required'), 'edited');
    repo.passwordSignInGate!.complete();
    await tester.pumpAndSettle();
    expect(find.text('All bookmarks'), findsOneWidget);
    expect(autofillFinishes(tester), [false]);
  });

  testWidgets('custom headers and API keys stay out of password autofill', (
    tester,
  ) async {
    await pumpApp(tester);
    await tester.tap(find.text('Advanced'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(field('Header name')).autofillHints,
      isNull,
    );
    expect(tester.widget<TextField>(field('Value')).autofillHints, isNull);
    await tester.tap(find.text('Advanced'));
    await tester.pumpAndSettle();
    await tester.enterText(field('Required'), 'unused');
    await tester.tap(find.text('API key'));
    await tester.pumpAndSettle();
    expect(autofillFinishes(tester), [false]);
    expect(find.byTooltip('Use saved login'), findsNothing);
    expect(tester.widget<TextField>(field('ak2_…')).autofillHints, isNull);
    await tester.enterText(field('ak2_…'), 'ak2_pasted');
    await tester.pump();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    expect(repo.apiKeySignIns, ['ak2_pasted']);
    expect(autofillFinishes(tester), [false]);
  });

  testWidgets('password sign-in reaches home and sign-out returns',
      (tester) async {
    await pumpApp(tester);

    await tester.enterText(address(), 'keep.example.com');
    await tester.enterText(field('you@example.com'), 'ada@example.com');
    await tester.enterText(field('Required'), 'pw');
    await tester.pump();
    expect(signInButton(tester).onPressed, isNotNull);

    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();

    expect(find.text('All bookmarks'), findsOneWidget);
    expect(find.text('Article a'), findsOneWidget);

    await tester.tap(find.byTooltip('Lists'));
    await tester.pumpAndSettle();
    expect(find.text('Ada'), findsOneWidget);
    expect(find.text('keep.example.com'), findsOneWidget);

    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Sign out'), 200);
    await tester.ensureVisible(find.text('Sign out'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sign out'));
    await tester.pumpAndSettle();
    // Confirm in the dialog.
    await tester.tap(find.widgetWithText(TextButton, 'Sign out'));
    await tester.pumpAndSettle();
    expect(find.text('Sign in to your Karakeep server'), findsOneWidget);
  });

  testWidgets('Check shows the server version', (tester) async {
    await pumpApp(tester);
    await tester.enterText(address(), 'keep.example.com');
    await tester.tap(find.text('Check'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Karakeep v0.33.0'), findsOneWidget);
  });

  testWidgets('SSO-only server moves to the API key form', (tester) async {
    repo.serverInfo = const ServerInfo(passwordAuthDisabled: true);
    await pumpApp(tester);
    await tester.enterText(address(), 'keep.example.com');
    await tester.tap(find.text('Check'));
    await tester.pumpAndSettle();

    expect(field('ak2_…'), findsOneWidget);
    expect(find.textContaining('uses single sign-on'), findsOneWidget);
  });

  testWidgets('Check stays on one line with large text', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpApp(tester);

    final check = find.text('Check');
    final lineHeight =
        tester.renderObject<RenderParagraph>(check).preferredLineHeight;
    expect(tester.getSize(check).height, lessThan(lineHeight * 1.5));
  });

  testWidgets('starts on the Karakeep Cloud address, with a sign-up link',
      (tester) async {
    await pumpApp(tester);
    expect(
      tester.widget<TextField>(address()).controller!.text,
      'https://cloud.karakeep.app',
    );
    expect(find.text('Sign up'), findsOneWidget);
  });

  testWidgets('Karakeep Cloud shortcut fills the address back in',
      (tester) async {
    await pumpApp(tester);
    await tester.enterText(address(), 'keep.example.com');
    await tester.pump();
    await tester.tap(find.text('Karakeep Cloud'));
    await tester.pump();
    expect(
      tester.widget<TextField>(address()).controller!.text,
      'https://cloud.karakeep.app',
    );
  });
}
