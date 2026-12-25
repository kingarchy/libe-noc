using System;
using System.IO;
using System.Text;

// Keep presentation settings separate from network targets and recorded sessions.
internal static class UiPreferences {
  static readonly string FileName = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "data", "appearance.ini");
  public static bool English { get; private set; }
  public static bool Light { get; private set; }

  static UiPreferences() {
    try {
      if(File.Exists(FileName)) Apply(File.ReadAllText(FileName).Trim());
    } catch(IOException) {} catch(UnauthorizedAccessException) {}
  }

  public static string Tr(string ru, string en) { return English ? en : ru; }

  static bool Apply(string value) {
    var parts = value.Split(' ');
    if(parts.Length != 2 || (parts[0] != "ru" && parts[0] != "en") ||
       (parts[1] != "light" && parts[1] != "dark")) return false;
    English = parts[0] == "en";
    Light = parts[1] == "light";
    return true;
  }

  public static void Save(string language, string theme) {
    string value = language + " " + theme;
    if(!Apply(value)) return;
    Directory.CreateDirectory(Path.GetDirectoryName(FileName));
    File.WriteAllText(FileName, value, new UTF8Encoding(false));
  }

  // NavigateToString uses an opaque origin, so browser storage isn't available.
  public static string Initialize(string html) {
    return html.Replace("<html lang=\"ru\" data-theme=\"dark\">",
      "<html lang=\"" + Tr("ru", "en") + "\" data-theme=\"" + (Light ? "light" : "dark") + "\">");
  }

  public static void SelfTest() {
    bool english = English, light = Light;
    try {
      foreach(string lang in new[]{"ru","en"}) foreach(string theme in new[]{"light","dark"}) {
        string sample = "<html lang=\"ru\" data-theme=\"dark\">";
        if(!Apply(lang + " " + theme) || Initialize(sample) != "<html lang=\"" + lang + "\" data-theme=\"" + theme + "\">")
          throw new Exception("Appearance initialization failed");
      }
      if(Apply("en purple") || Apply("ru dark extra") || Apply("de dark") || !English || Light)
        throw new Exception("Appearance validation failed");
      Console.WriteLine("Language and theme PASS");
    } finally { English = english; Light = light; }
  }
}
