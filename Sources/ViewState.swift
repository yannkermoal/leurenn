import SwiftUI

/// L'état local d'une vue. À utiliser à la place de `@State` : depuis le SDK de macOS 27, `@State` est une macro
/// dont le module n'est livré qu'avec Xcode, et `./build.sh` doit marcher avec les seuls outils en ligne de commande.
/// Cet alias désigne le type d'origine, sans la macro.
typealias ViewState<Value> = SwiftUI.State<Value>
