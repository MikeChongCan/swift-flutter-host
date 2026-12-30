import Foundation

/// Spoken meanings of common system symbols. The Material glyph used to
/// draw a symbol can have a different name, or several different meanings.
enum SymbolLabels {
    static func name(_ symbol: String, locale: Locale) -> String {
        let language = locale.language
        func label(_ english: String, fr: String, es: String, de: String, ja: String, zh: String, hant: String? = nil) -> String {
            switch language.languageCode?.identifier {
            case "fr": return fr
            case "es": return es
            case "de": return de
            case "ja": return ja
            case "zh": return language.script?.identifier == "Hant" ? hant ?? zh : zh
            default: return english
            }
        }

        // Most filled symbols keep their meaning. A few identify a
        // different object and need their own name.
        if symbol == "rectangle.stack.fill" {
            return label("Album", fr: "Album", es: "Álbum", de: "Album", ja: "アルバム", zh: "相册", hant: "相簿")
        }
        let base = symbol.hasSuffix(".fill") ? symbol.dropLast(5) : symbol[...]
        switch base {
        case "rectangle.stack":
            return label("Stack Of Rectangles", fr: "Pile de rectangles", es: "Pila de rectángulos", de: "Gestapelte Rechtecke", ja: "重なった長方形", zh: "堆叠的矩形", hant: "堆疊的矩形")
        case "chevron.down", "chevron.down.circle":
            return label("Go Down", fr: "Descendre", es: "Bajar", de: "Nach unten", ja: "下へ", zh: "向下")
        case "chevron.up", "chevron.up.circle":
            return label("Go Up", fr: "Monter", es: "Subir", de: "Nach oben", ja: "上へ", zh: "向上")
        case "chevron.left", "chevron.backward":
            return label("Back", fr: "Retour", es: "Atrás", de: "Zurück", ja: "戻る", zh: "返回")
        case "chevron.right", "chevron.forward":
            return label("Forward", fr: "Suivant", es: "Adelante", de: "Vorwärts", ja: "進む", zh: "前进", hant: "前進")
        case "chevron.left.circle":
            return label("Go Left", fr: "À gauche", es: "Ir a la izquierda", de: "Nach links", ja: "左へ", zh: "向左")
        case "chevron.right.circle":
            return label("Go Right", fr: "À droite", es: "Ir a la derecha", de: "Nach rechts", ja: "右へ", zh: "向右")
        case "star":
            return label("Favorite", fr: "Favori", es: "Favorito", de: "Favorit", ja: "お気に入り", zh: "收藏")
        case "heart":
            return label("Love", fr: "J’aime", es: "Me gusta", de: "Gefällt mir", ja: "いいね", zh: "喜欢", hant: "喜歡")
        case "circle":
            return label("Circle", fr: "Cercle", es: "Círculo", de: "Kreis", ja: "円", zh: "圆形", hant: "圓形")
        case "checkmark", "checkmark.circle", "checkmark.square":
            return label("Selected", fr: "Sélectionné", es: "Seleccionado", de: "Ausgewählt", ja: "選択済み", zh: "已选中", hant: "已選取")
        case "plus", "plus.circle":
            return label("Add", fr: "Ajouter", es: "Añadir", de: "Hinzufügen", ja: "追加", zh: "添加", hant: "新增")
        case "minus", "minus.circle":
            return label("Remove", fr: "Retirer", es: "Quitar", de: "Entfernen", ja: "取り除く", zh: "移除")
        case "xmark", "xmark.circle":
            return label("Close", fr: "Fermer", es: "Cerrar", de: "Schließen", ja: "閉じる", zh: "关闭", hant: "關閉")
        case "ellipsis", "ellipsis.circle":
            return label("More", fr: "Plus", es: "Más", de: "Mehr", ja: "その他", zh: "更多")
        case "folder":
            return label("Move", fr: "Déplacer", es: "Mover", de: "Bewegen", ja: "移動", zh: "移动", hant: "移動")
        case "trash":
            return label("Trash", fr: "Corbeille", es: "Papelera", de: "Papierkorb", ja: "ゴミ箱", zh: "废纸篓", hant: "垃圾桶")
        case "magnifyingglass":
            return label("Search", fr: "Rechercher", es: "Buscar", de: "Suchen", ja: "検索", zh: "搜索", hant: "搜尋")
        case "gear":
            return label("Settings", fr: "Réglages", es: "Ajustes", de: "Einstellungen", ja: "設定", zh: "设置", hant: "設定")
        case "gearshape":
            return label("Gear Shape", fr: "Engrenage", es: "Engranaje", de: "Zahnrad", ja: "歯車", zh: "齿轮", hant: "齒輪")
        case "pencil":
            return label("Edit", fr: "Modifier", es: "Editar", de: "Bearbeiten", ja: "編集", zh: "编辑", hant: "編輯")
        case "square.and.pencil":
            return label("Compose", fr: "Rédiger", es: "Redactar", de: "Verfassen", ja: "作成", zh: "撰写", hant: "撰寫")
        case "square.and.arrow.up":
            return label("Share", fr: "Partager", es: "Compartir", de: "Teilen", ja: "共有", zh: "分享")
        case "info.circle":
            return label("Info", fr: "Informations", es: "Información", de: "Info", ja: "情報", zh: "信息", hant: "資訊")
        case "bell":
            return label("Notifications", fr: "Notifications", es: "Notificaciones", de: "Mitteilungen", ja: "通知", zh: "通知")
        case "person":
            return label("Person Silhouette", fr: "Silhouette", es: "Silueta de persona", de: "Personenumriss", ja: "人のシルエット", zh: "人物剪影")
        default:
            let words = symbol.split(separator: ".").filter { $0 != "fill" }
            return words.isEmpty ? symbol : words.joined(separator: " ")
        }
    }
}
