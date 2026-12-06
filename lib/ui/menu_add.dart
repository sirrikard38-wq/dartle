import 'package:web/web.dart' as web;

/// What the menu's one + has open: nothing, the choice (New club / Join
/// club), or the box of one of them (the new club's name, or the club's
/// password). Kept while the menu is drawn again.
enum MenuAdd { none, choose, create, join }

MenuAdd menuAdd = MenuAdd.none;

/// A club's button on the menu (its Plan or its Felgalizacija): the club it
/// belongs to (its password: a Plan and a Felgalizacija of one club share
/// it), the name, and the button.
typedef MenuClubItem = ({String club, String name, web.HTMLElement button});
