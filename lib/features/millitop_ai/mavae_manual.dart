/// Mavae's MILLITOP manual: what every part of the app does, in plain words.
///
/// Mavae answers "how do I…", "where is…" and "why…" questions from here
/// instead of guessing. Each topic can offer a button that opens the screen
/// it talks about. Keep answers short (2-4 sentences) and true to the app;
/// when a feature changes, update its topic and the manual test.
library;

/// Screens a manual answer can open (see MavaeHost.openMatch).
abstract final class MavaeScreens {
  static const liveTv = 'livetv';
  static const movies = 'movies';
  static const music = 'music';
  static const podcasts = 'podcasts';
  static const youtube = 'youtube';
  static const playlists = 'playlists';
  static const appStore = 'appstore';
  static const settings = 'settings';
  static const account = 'account';
  static const messages = 'messages';
  static const search = 'search';

  /// Mavae's stories and books read aloud, and her classes (Learn).
  static const stories = 'stories';
  static const learn = 'learn';
  /// MILLITOP Home Hub; `homehub:/calendar` opens a Home Hub page.
  static const homeHub = 'homehub';
}

class MavaeManualTopic {
  const MavaeManualTopic({
    required this.id,
    required this.title,
    required this.keywords,
    required this.answer,
    this.screen,
    this.screenLabel,
  });

  final String id;
  final String title;

  /// Words and phrases people use for this topic (lower case).
  final List<String> keywords;
  final String answer;

  /// Optional screen to offer (one of [MavaeScreens]).
  final String? screen;
  final String? screenLabel;
}

const mavaeManual = <MavaeManualTopic>[
  MavaeManualTopic(
    id: 'remote',
    title: 'Using the remote',
    keywords: ['remote', 'd-pad', 'dpad', 'arrow', 'arrows', 'buttons', 'navigate', 'move around', 'select', 'ok button', 'go back', 'back button', 'controller', 'rii', 'keyboard'],
    answer:
        'Use the arrow keys to move; the highlighted item has a white outline. '
        'Press OK (or Enter) to open it, and Back (or Esc) to go back. '
        'The left side of the screen is the menu: press left to reach it, right to return to the page.',
  ),
  MavaeManualTopic(
    id: 'search',
    title: 'Searching',
    keywords: ['search', 'find something', 'look for', 'type', 'on-screen keyboard', 'onscreen keyboard', 'no keyboard', 'without a keyboard', 'letters'],
    answer:
        'Choose Search on Home or in the menu, type what you want, and results for channels, movies, shows and music appear together. '
        'No keyboard? Press OK on the empty search box (or the keyboard button) for big on-screen keys. '
        'You can also type a question, like “Is the Browns game on tonight?”, and I’ll answer it.',
    screen: MavaeScreens.search,
    screenLabel: 'Open Search',
  ),
  MavaeManualTopic(
    id: 'mavae',
    title: 'What Mavae can do',
    keywords: ['mavae', 'what can you do', 'who are you', 'assistant', 'ask you', 'help me find', 'voice'],
    answer:
        'I can find movies, shows, channels and music, pick something by mood (“Play something funny”), '
        'pick up where you left off (“Continue The Bear”), recommend titles from what you watch, '
        'tell you when and where a game is on and record it, set the sleep timer and sounds, and explain how MILLITOP works. '
        'Open me with Ask Mavae on Home, the sparkle button, or the F2 key. When I suggest a change, nothing happens until you confirm it.',
  ),
  MavaeManualTopic(
    id: 'live-tv',
    title: 'Live TV',
    keywords: ['live tv', 'channels', 'channel', 'tv channels', 'watch tv', 'cable', 'iptv', 'change channel', 'channel list'],
    answer:
        'Choose Live TV in the menu. Pick a source at the top, then a channel; the guide shows what’s on now and next. '
        'Your last channel is also on Home under Continue watching, so one press takes you back to it.',
    screen: MavaeScreens.liveTv,
    screenLabel: 'Open Live TV',
  ),
  MavaeManualTopic(
    id: 'guide',
    title: 'The TV guide',
    keywords: ['guide', 'epg', 'what’s on', "what's on", 'whats on', 'program', 'programme', 'schedule', 'listings', 'no guide', 'guide not working', 'no guide info'],
    answer:
        'Open Live TV and choose Guide to see what’s on each channel. Quick “on now” info appears for the channels on screen within seconds; '
        'the full guide for a large provider can take a minute to load. '
        'If a channel says “No guide info”, your provider doesn’t publish listings for it, though the channel itself still plays.',
    screen: MavaeScreens.liveTv,
    screenLabel: 'Open Live TV',
  ),
  MavaeManualTopic(
    id: 'sports',
    title: 'Finding a game',
    keywords: ['sports', 'game on', 'find a game', 'espn', 'espn+', 'espn plus', 'what channel is the game'],
    answer:
        'Just ask me, for example “Is the Browns game on tonight?” or “What channel is Ohio State on?”. '
        'I check the online schedule, your channel names (ESPN+ event channels are named after the game) and your TV guide, then offer the channel to watch.',
  ),
  MavaeManualTopic(
    id: 'movies',
    title: 'Movies & Series',
    keywords: ['movies', 'movie', 'series', 'shows', 'tv shows', 'vod', 'on demand', 'films', 'genre', 'shuffle', 'filter', 'sort', 'recently added', 'in theaters'],
    answer:
        'Choose Movies & Series in the menu. Use the Source and Movies/Series buttons, Category, and genre chips to narrow things down; '
        'Sort includes In Theaters and Recently Added, and Shuffle picks something at random. '
        'It shows a loading window with progress while large libraries load.',
    screen: MavaeScreens.movies,
    screenLabel: 'Open Movies & Series',
  ),
  MavaeManualTopic(
    id: 'jellyfin',
    title: 'Jellyfin libraries',
    keywords: ['jellyfin', 'my library', 'home movies', 'my movies', 'media server', 'quick connect', 'connect jellyfin'],
    answer:
        'Your Jellyfin movies and shows appear inside Movies & Series alongside everything else. '
        'To connect, open Movies & Series and use the Jellyfin connect option: sign in with Quick Connect or your Jellyfin password, then choose which libraries to show.',
    screen: MavaeScreens.movies,
    screenLabel: 'Open Movies & Series',
  ),
  MavaeManualTopic(
    id: 'continue',
    title: 'Continue watching',
    keywords: ['continue watching', 'resume', 'pick up where', 'where i left off', 'remove from continue', 'last watched', 'recently watched'],
    answer:
        'Home’s Continue watching row shows your last channel, movie or show, song and podcasts. Press OK on a card to pick up where you left off. '
        'To remove a channel or movie from the row, hold OK (long-press) or press the Menu key on it.',
  ),
  MavaeManualTopic(
    id: 'music',
    title: 'Music',
    keywords: ['music', 'songs', 'song', 'artist', 'album', 'playlist music', 'listen'],
    answer:
        'Choose Music in the menu to browse artists and albums and start playing. If it says it’s disconnected, reconnect it first. '
        'Your last song is on Home under Continue watching, and a mini player keeps playing while you move around.',
    screen: MavaeScreens.music,
    screenLabel: 'Open Music',
  ),
  MavaeManualTopic(
    id: 'podcasts',
    title: 'Podcasts',
    keywords: ['podcast', 'podcasts', 'episode', 'episodes', 'follow a show'],
    answer:
        'Open Podcasts from Your apps on Home. Search for shows, follow them, and pick up episodes where you stopped. '
        'You can change playback speed, skip back 15 or forward 30 seconds, and download episodes for offline listening.',
    screen: MavaeScreens.podcasts,
    screenLabel: 'Open Podcasts',
  ),
  MavaeManualTopic(
    id: 'stories',
    title: 'Stories and learning with Mavae',
    keywords: ['story', 'stories', 'bedtime story', 'read aloud', 'read a book', 'lesson', 'lessons', 'class', 'classes', 'tutor', 'homework', 'report card'],
    answer:
        'Press Read a story at the bottom of Home, or just ask me: "tell me a story about…" or "teach me…". '
        'I make up stories from a few minutes to an hour (each character gets their own voice), read books from the library, '
        'stop for questions and carry on where we left off. "Get it ready for bedtime" prepares it ahead so it plays straight through. '
        'In Learn I plan a class, teach each lesson at your pace, answer questions and check what you learned; progress and report cards are also in Drive → Study.',
    screen: MavaeScreens.stories,
    screenLabel: 'Open stories',
  ),
  MavaeManualTopic(
    id: 'youtube',
    title: 'YouTube',
    keywords: ['youtube', 'videos', 'watch later', 'subscriptions', 'subscribe'],
    answer:
        'Open YouTube from Your apps on Home. Search, browse channels and playlists, save to Watch later, and subscribe; '
        'subscriptions and history stay on MILLITOP, no Google sign-in needed.',
    screen: MavaeScreens.youtube,
    screenLabel: 'Open YouTube',
  ),
  MavaeManualTopic(
    id: 'playlists',
    title: 'Playlists & Favorites',
    keywords: ['favorites', 'favourite', 'favorite', 'playlist', 'playlists', 'saved', 'save for later', 'for you', 'discover'],
    answer:
        'Choose Playlist in the menu for your playlists and the Favorites tab, which gathers saved channels, movies, shows, songs, podcast episodes and YouTube videos. '
        'Discover (under More) has For you and Recently enjoyed.',
    screen: MavaeScreens.playlists,
    screenLabel: 'Open Playlists',
  ),
  MavaeManualTopic(
    id: 'picks',
    title: 'Something to watch',
    keywords: ['recommend', 'recommendation', 'suggest', 'what should i watch', 'picked for you', 'something funny', 'mood', 'bored'],
    answer:
        'Home’s Picked for you row suggests movies and shows based on what you watch and search for, with new arrivals first. '
        'You can also ask me, like “What should I watch?”, “Play something funny” or “Find a scary movie”.',
  ),
  MavaeManualTopic(
    id: 'recordings',
    title: 'Recordings',
    keywords: ['record', 'recording', 'recordings', 'dvr'],
    answer:
        'Choose Recordings under More in the menu to see and play what you’ve recorded. '
        'To record a game, ask me about it, like “Do the Browns play Sunday?”, and choose Yes, record it. '
        'In Live TV you can also schedule a recording from the guide.',
  ),
  MavaeManualTopic(
    id: 'sleep',
    title: 'Sleep timer & sleep sounds',
    keywords: ['sleep', 'sleep timer', 'timer', 'turn off', 'fall asleep', 'rain sounds', 'white noise', 'sleep sounds', 'thunder'],
    answer:
        'Use the Sleep sounds & timer button at the bottom of the screen, or just ask me, like “Set a sleep timer for 45 minutes” or “Play rain sounds”. '
        'I’ll show what I’m about to change and you confirm it.',
  ),
  MavaeManualTopic(
    id: 'profiles',
    title: 'Profiles',
    keywords: ['profile', 'profiles', 'switch user', 'switch profile', 'who is watching', 'another person', 'kids profile'],
    answer:
        'Each profile has its own favorites, history, Continue watching and theme. Use Switch profile at the bottom of the screen to change who’s watching.',
  ),
  MavaeManualTopic(
    id: 'themes',
    title: 'Themes',
    keywords: ['theme', 'themes', 'colors', 'colours', 'look', 'dark mode', 'change the look'],
    answer:
        'Choose Themes at the bottom of the menu to change MILLITOP’s colors and style. Each profile keeps its own theme.',
  ),
  MavaeManualTopic(
    id: 'weather',
    title: 'Weather',
    keywords: ['weather', 'temperature', 'forecast', 'location'],
    answer:
        'The weather is at the top right of Home. Select it to refresh, turn location on or off, or see details. '
        'It uses this device’s location and U.S. National Weather Service forecasts.',
  ),
  MavaeManualTopic(
    id: 'messages',
    title: 'Messages',
    keywords: ['messages', 'message', 'notice', 'notices', 'announcement', 'updates from support', 'inbox'],
    answer:
        'Choose Messages under More in the menu to read notes from your support team; the number beside it shows how many are new.',
    screen: MavaeScreens.messages,
    screenLabel: 'Open Messages',
  ),
  MavaeManualTopic(
    id: 'account',
    title: 'Account & billing',
    keywords: ['account', 'bill', 'billing', 'invoice', 'payment', 'pay', 'balance', 'locked', 'service locked', 'subscription'],
    answer:
        'Choose Account under More to see your balance and invoices. If the service is locked for billing, only Account works until it’s restored. '
        'You can also ask me “What do I owe?”.',
    screen: MavaeScreens.account,
    screenLabel: 'Open Account',
  ),
  MavaeManualTopic(
    id: 'support',
    title: 'Getting help',
    keywords: ['support', 'get help', 'contact', 'technician', 'problem', 'not working', 'broken', 'issue', 'request status', 'ticket'],
    answer:
        'Choose Get help in the menu to reach your support team with Support Assist. '
        'To check on something you already asked for, ask me “What’s the status of my request?”.',
  ),
  MavaeManualTopic(
    id: 'connection',
    title: 'Signing in & connection',
    keywords: ['connected', 'disconnected', 'pair', 'pairing', 'pairing code', 'offline', 'internet', 'connection', 'sign in', 'log in', 'login', 'sign out', 'log out', 'password', 'forgot password', 'new device'],
    answer:
        'On a new device, sign in with your email and password, then pick your profile. That adds the device to your household automatically; there are no pairing codes. '
        'Forgot your password? Choose Forgot password? on the sign-in screen and we will email you a link. '
        "Don't have a login yet? Ask your household's account owner to invite you from Account > Household logins. "
        'The Connected/Disconnected button at the bottom shows whether this device is online and who is signed in; select it to sign out.',
  ),
  MavaeManualTopic(
    id: 'logins',
    title: 'Adding people to your account',
    keywords: ['add user', 'add users', 'add a user', 'add someone', 'add people', 'add a person', 'new user', 'invite', 'invite someone', 'household logins', 'account owner', 'members', 'share my account', 'share account', 'remove user', 'remove someone', 'family members', 'who can sign in'],
    answer:
        'Your household works like a Netflix account. The account owner opens Account, scrolls to Household logins and uses Invite someone, or just tells me “invite” and their email. '
        'They get an email, choose a password and can sign in on any TV, PC or phone with the same profiles; only the owner sees billing. '
        'Send again resends an expired invite, and Remove signs that person out of their devices.',
  ),
  MavaeManualTopic(
    id: 'homehub',
    title: 'MILLITOP Home Hub',
    keywords: ['home hub', 'homehub', 'the hub', 'family hub', 'go to the hub', 'family calendar', 'chores', 'shopping list', 'grocery list', 'meal planner', 'recipes', 'gold stars', 'daily agenda'],
    answer:
        'Home Hub is your family hub: calendar, chores, shopping list, meal planner, recipes, messages and the Gold Star Club. '
        'Choose Go to Home Hub (in the menu, or ask me) and you are signed in with the same email automatically. '
        'In Home Hub, Open MILLITOP TV brings you back here, and I am there too: tap Ask Mavae.',
    screen: MavaeScreens.homeHub,
    screenLabel: 'Go to Home Hub',
  ),
  MavaeManualTopic(
    id: 'apps',
    title: 'Apps & App Store',
    keywords: ['app', 'apps', 'app store', 'add app', 'add an app', 'install', 'arrange apps', 'move apps', 'web app', 'url app'],
    answer:
        'Your apps are on Home under Your apps. Use Arrange apps to change their order, Add URL app to add a website, or Settings > App Store for more apps.',
    screen: MavaeScreens.appStore,
    screenLabel: 'Open App Store',
  ),
  MavaeManualTopic(
    id: 'stop',
    title: 'Stopping playback',
    keywords: ['stop playing', 'stop playback', 'picture in picture', 'pip', 'small video', 'mini player', 'close video'],
    answer:
        'When a small picture-in-picture video is open, choose Stop playback at the bottom of the menu to close it.',
  ),
  MavaeManualTopic(
    id: 'settings',
    title: 'Settings',
    keywords: ['settings', 'setup', 'set up', 'preferences', 'options', 'files', 'folders'],
    answer:
        'Choose Settings at the bottom of the menu for sources, players, subtitles, files and other options.',
    screen: MavaeScreens.settings,
    screenLabel: 'Open Settings',
  ),
];

/// Words that mark a question about using MILLITOP rather than about content.
final _howToCue = RegExp(
  r"\b(how|where|why|help|explain|what (is|are|does)|can i|can't|cant|won't|wont|doesn't|doesnt|isn't|isnt|not working|show me how|teach)\b",
);

bool mavaeLooksLikeHowTo(String text) => _howToCue.hasMatch(text.toLowerCase());

/// The best manual topic for [question], or null when nothing fits well.
MavaeManualTopic? mavaeManualLookup(String question) {
  final text = ' ${question.toLowerCase().replaceAll(RegExp(r"[^a-z0-9+'’ -]"), ' ')} ';
  MavaeManualTopic? best;
  var bestScore = 0;
  for (final topic in mavaeManual) {
    var score = 0;
    for (final keyword in topic.keywords) {
      if (text.contains(' $keyword ') ||
          text.contains(' $keyword') && keyword.contains(' ')) {
        // Longer phrases are stronger evidence than single words.
        score += keyword.contains(' ') ? 3 : 2;
      }
    }
    if (score > bestScore) {
      bestScore = score;
      best = topic;
    }
  }
  return bestScore >= 2 ? best : null;
}
