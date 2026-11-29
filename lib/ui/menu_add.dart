/// What the menu's one + has open: nothing, the choice (Add Plan / Add
/// Felgalizacija), or the box of one of them (a new name, or a password to
/// join). Kept while the menu is drawn again.
enum MenuAdd { none, choose, plan, felga }

MenuAdd menuAdd = MenuAdd.none;
