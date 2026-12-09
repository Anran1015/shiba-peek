using System;
using System.Reflection;

internal static class LanguageChecks {
    internal static void Verify(Assembly assembly) {
        var type = assembly.GetType("ShibaPeek.PetLanguage", true);
        const BindingFlags flags = BindingFlags.Static | BindingFlags.NonPublic;
        Action<bool,string> check = (ok, detail) => { if (!ok) throw new Exception(detail); };
        Func<string[],string> match = tags => (string)type.GetMethod("Match",flags).Invoke(null,new object[]{tags});
        Action<string,string[]> launch = (saved,args) => type.GetMethod("Initialize",flags).Invoke(null,new object[]{saved,args});
        Func<string> choice = () => (string)type.GetProperty("Choice",flags).GetValue(null);
        Func<string> shown = () => (string)type.GetMethod("Text",flags).Invoke(null,new object[]{"Source","任务来源"});
        check(match(new[]{"fr", "ZH_Hant", "en-US"}) == "zh", "First supported system UI language");
        check(match(new[]{"en-GB", "zh-CN"}) == "en", "System UI order");
        check(match(new[]{"de", "eng"}) == "en", "Unsupported locales fall back to English");
        launch(null,new string[0]); check(choice() == "system", "Existing users follow the system");
        launch("unknown",new string[0]); check(choice() == "system", "Unknown saved preference");
        launch("zh",new[]{"--lang","en"});check(choice() == "en" && shown() == "Source", "English process override");
        launch("en",new[]{"--lang","zh"});check(choice() == "zh" && shown() == "任务来源", "Chinese process override");
        launch("zh",new string[0]);check(choice() == "zh", "Unflagged launch restores saved preference");
        foreach(var args in new[]{new[]{"--lang"},new[]{"--lang","system"},new[]{"--lang","bad","--lang","en"}}){
            launch("zh",args);check(choice()=="zh", "Ignore malformed first language argument");
        }
        type.GetMethod("Select",flags).Invoke(null,new object[]{"en"});check(shown()=="Source", "Menu choice applies immediately");
        type.GetMethod("Select",flags).Invoke(null,new object[]{"system"});check(choice()=="system", "Restore system mode");
    }
}
