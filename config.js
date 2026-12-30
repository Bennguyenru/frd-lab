// FRD Lab Hub settings. These values are public by design: the database rules protect the data.
// Never put the service_role or secret key here.
window.FRD_CONFIG = {
  supabaseUrl: "https://aafopsdcikxsakyiscjn.supabase.co",
  supabaseKey: "sb_publishable_z-atGUKwHVIAJ0pz1pWwNw_590mVjof",
  contactEmail: "",   // optional: a lab email sent to Crossref/Unpaywall with DOI lookups (enables open-access links)
  iosApp: "",   // App Store link, https://apps.apple.com/...; "Get the app" shows the button once this is set
  androidApk: "",   // "download/frd-lab.apk" once the file has been tried on a real phone
  androidVersion: "1.0.0"
};
