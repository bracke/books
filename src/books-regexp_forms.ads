with Guikit.Regexp_Forms;
with Books.Localization;

--  Guikit's regexp helper, as Files has it, in Books' words: its catalogue
--  holds Files' regexp.* messages in every language Books speaks.
package Books.Regexp_Forms is new Guikit.Regexp_Forms (Books.Localization.Text);
