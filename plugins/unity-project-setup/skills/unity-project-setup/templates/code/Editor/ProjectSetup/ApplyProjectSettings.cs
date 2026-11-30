using UnityEditor;
using UnityEngine;

namespace {{PREFIX}}.Editor.ProjectSetup
{
    /// <summary>
    /// Applies the settings this project's workflow depends on, through the Editor API (Tools > Project Setup > Apply Defaults).
    /// Only version-control settings, product/company names when they were given at scaffold time, and fast Enter Play Mode when it was chosen, are applied. Game-specific choices — screen orientation, input handling,
    /// color space, target platforms — are left to the project and are never changed here.
    /// ProjectSettings/*.asset files are deliberately not copied: their format changes between Unity versions, so overwriting them breaks settings or is silently ignored.
    /// Safe to run repeatedly.
    /// </summary>
    public static class ApplyProjectSettings
    {
        // ---- Tune here (values filled in by the scaffold; empty = keep what the project already has) ----
        private const string ProductName = "{{PRODUCT}}";
        private const string CompanyName = "{{COMPANY}}";

        // Fast Enter Play Mode (Domain Reload off) is opt-in. When true, Play starts almost instantly, but static fields keep their
        // values between Play sessions, so mutable statics must be reset on Play (docs/coding-guidelines.md section 3).
        // When false, the Enter Play Mode settings are left as they are (Unity's default reloads the domain on every Play).
        private static readonly bool s_disableDomainReload = {{DISABLE_DOMAIN_RELOAD}};

        /// <summary>Applies the defaults and logs one Console line per changed group.</summary>
        [MenuItem("Tools/Project Setup/Apply Defaults")]
        public static void ApplyDefaults()
        {
            // Assets must be stored as YAML text for git diffs and merges to work.
            EditorSettings.serializationMode = SerializationMode.ForceText;
            VersionControlSettings.mode = "Visible Meta Files";
            Log("Asset Serialization = Force Text, Version Control = Visible Meta Files");

            // Renaming moves persistentDataPath and PlayerPrefs, so existing names are only replaced when a new one was given.
            if (!string.IsNullOrEmpty(ProductName))
                PlayerSettings.productName = ProductName;
            if (!string.IsNullOrEmpty(CompanyName))
                PlayerSettings.companyName = CompanyName;
            Log($"Product = {PlayerSettings.productName}, Company = {PlayerSettings.companyName}");

            SetEnterPlayMode();

            // Writing settings to disk is left to Unity (File > Save Project, or on Editor exit). AssetDatabase.SaveAssets() is not called:
            // it would also save other assets the user is editing.
            Log(Application.isBatchMode
                ? "Done — the settings files are written when this batch-mode run quits. Orientation, input handling and color space were not changed."
                : "Done — use File > Save Project to write the settings files. Orientation, input handling and color space were not changed.");
        }

        /// <summary>Only when fast Play Mode was chosen: enables Enter Play Mode Options with Domain Reload disabled (Scene Reload stays on). Set via serialized properties because the API name differs across versions.</summary>
        private static void SetEnterPlayMode()
        {
            if (!s_disableDomainReload)
            {
                Log("Enter Play Mode = left unchanged (fast Play Mode not requested)");
                return;
            }

            var asset = GetSettingsAsset("ProjectSettings/EditorSettings.asset");
            if (asset == null)
            {
                Debug.LogWarning("[ProjectSetup] EditorSettings.asset not found. Set it manually in Project Settings > Editor > Enter Play Mode Settings.");
                return;
            }

            var so = new SerializedObject(asset);
            var enabled = so.FindProperty("m_EnterPlayModeOptionsEnabled");
            var options = so.FindProperty("m_EnterPlayModeOptions");
            if (enabled == null || options == null)
            {
                Debug.LogWarning("[ProjectSetup] This Unity version uses different Enter Play Mode property names. Set it manually in Project Settings > Editor.");
                return;
            }

            enabled.boolValue = true;
            options.intValue = (int)EnterPlayModeOptions.DisableDomainReload;
            so.ApplyModifiedPropertiesWithoutUndo();
            Log("Enter Play Mode = Domain Reload off, Scene Reload on");
        }

        private static Object GetSettingsAsset(string path)
        {
            var assets = AssetDatabase.LoadAllAssetsAtPath(path);
            return assets != null && assets.Length > 0 ? assets[0] : null;
        }

        private static void Log(string message) => Debug.Log($"[ProjectSetup] {message}");
    }
}
