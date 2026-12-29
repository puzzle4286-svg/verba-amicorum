/// `--dart-define=POSTBOX_PROFILE=dev` builds the Dev app: its own data file, an offline
/// demo mailbox and sample letters. It never talks to a real server or touches real data.
const isDevProfile = String.fromEnvironment('POSTBOX_PROFILE') == 'dev';
