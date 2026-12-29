# Orbylis Desktop: always use the UTF-8 variant of the user's locale.
# A locale without a codeset ("en_US") is ISO-8859-1 to glibc, which garbles any character outside it. Accounts
# made by earlier versions of Initial Setup have one in their user record. greetd reads /etc/profile when it
# starts the session, so this covers the desktop as well as login shells.
_orbylis_utf8_locale() {
    _orbylis_name=${1%%@*}
    _orbylis_modifier=${1#"$_orbylis_name"}
    case $_orbylis_name in
        ""|C|POSIX|*.*) printf '%s' "$1"; return ;;
        *_*) ;;
        ar) _orbylis_name=ar_EG ;;
        ca) _orbylis_name=ca_ES ;;
        cs) _orbylis_name=cs_CZ ;;
        da) _orbylis_name=da_DK ;;
        el) _orbylis_name=el_GR ;;
        en) _orbylis_name=en_US ;;
        ja) _orbylis_name=ja_JP ;;
        ko) _orbylis_name=ko_KR ;;
        sv) _orbylis_name=sv_SE ;;
        uk) _orbylis_name=uk_UA ;;
        zh) _orbylis_name=zh_CN ;;
        *) _orbylis_name=${_orbylis_name}_$(printf '%s' "$_orbylis_name" | tr '[:lower:]' '[:upper:]') ;;
    esac
    # Only a locale that exists, otherwise leave the value alone
    if locale -a 2>/dev/null | grep -qix "$_orbylis_name\.utf-\?8$_orbylis_modifier"; then
        printf '%s' "$_orbylis_name.UTF-8$_orbylis_modifier"
    else
        printf '%s' "$1"
    fi
}

if [ -n "${LANG-}" ]; then
    case $LANG in
        C|POSIX|*.*) ;;
        *) LANG=$(_orbylis_utf8_locale "$LANG"); export LANG ;;
    esac
fi
unset -f _orbylis_utf8_locale
unset _orbylis_name _orbylis_modifier
