(() => {
  const form = document.querySelector("form");
  const status = document.querySelector("#mobile-status");
  const controls = document.querySelector("#mobile-controls");
  const mobile = document.querySelector("#mobile");
  const save = document.querySelector("#save-mobile");
  const config = window.campusSupabase;
  const notice = (message) => { status.textContent = message; };

  if (!config || !window.supabase || location.protocol === "file:") {
    notice("Open CampusFind through the local server and sign in to change your mobile number.");
    return;
  }

  const client = window.campusClient ??= window.supabase.createClient(config.url, config.publishableKey);

  async function init() {
    if (sessionStorage.getItem("campusfind-demo-mode") === "yes") {
      notice("Sign in to a live account to change your mobile number.");
      return;
    }
    const { data, error } = await client.auth.getUser();
    if (error || !data?.user) return;
    const { data: account, error: profileError } = await client.from("campus_profiles").select("role,mobile").single();
    if (profileError) {
      notice("Your verified profile could not be loaded.");
      return;
    }

    const back = document.querySelector("#mobile-dashboard");
    back.href = account.role === "student" ? "dashboard.html" : "staff.html";
    back.hidden = false;
    document.querySelector("#profile-email").textContent = data.user.email || "";
    mobile.value = account.mobile || "";
    controls.disabled = false;
    notice("You can update the mobile number linked to your account.");

    form.addEventListener("submit", async (event) => {
      event.preventDefault();
      const normalized = mobile.value.trim().replace(/[\s()+-]/g, "");
      if (!/^[0-9]{10,15}$/.test(normalized)) { notice("Enter a valid mobile number with 10 to 15 digits."); return; }

      save.disabled = true;
      notice("Saving your mobile number…");
      try {
        const { data: updated, error: saveError } = await client.rpc("campus_change_my_mobile", { new_mobile: normalized });
        if (saveError) throw saveError;
        mobile.value = updated;
        notice("Mobile number updated.");
      } catch (error) {
        if (error?.code === "PGRST202") notice("Mobile editing is awaiting its database setup. Contact the CampusFind administrator.");
        else if (error?.code === "23505") notice("This mobile number is already linked to another account.");
        else notice("Could not update your mobile number. Check your sign-in and try again.");
      } finally {
        save.disabled = false;
      }
    });
  }

  init().catch(() => notice("Your profile could not be loaded. Please refresh."));
})();
