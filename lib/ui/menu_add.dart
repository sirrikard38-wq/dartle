/// What the menu's one + has open: nothing, the choice (New club / Join
/// club), or the box of one of them (the new club's name, or the club's
/// password). Kept while the menu is drawn again.
enum MenuAdd { none, choose, create, join }

MenuAdd menuAdd = MenuAdd.none;
