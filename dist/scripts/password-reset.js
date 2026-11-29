(() => {
  const config = window.campusSupabase;
  const status = document.querySelector("#recovery-status");
  const send = document.querySelector("#send-recovery");
  const change = document.querySelector("#change-password");

  const notice = (text) => { status.hidden = false; status.textContent = text; };
  if (!config || !window.supabase || location.protocol === "file:") {
    notice("Open CampusFind in your browser through the local server or deployed site.");
    return;
  }

  const client = window.campusClient ??= window.supabase.createClient(config.url, config.publishableKey);
  const recoveryState = new URLSearchParams(location.hash.slice(1));

  function submit(form, handler) {
    const button = form.querySelector("[type=submit]");
    button.disabled = false;
    form.addEventListener("submit", async (event) => {
      event.preventDefault();
      button.disabled = true;
      try { await handler(); }
      catch (error) { notice(error?.message || "Password recovery could not be completed."); }
      finally { button.disabled = false; }
    });
  }

  function showChangeForm() {
    send.hidden = true;
    change.hidden = false;
    notice("Enter your new password.");
  }

  client.auth.onAuthStateChange((event) => {
    if (event === "PASSWORD_RECOVERY") showChangeForm();
  });

  if (recoveryState.get("error")) notice("This reset link is invalid or expired. Request a new link.");

  submit(send, async () => {
    const { error } = await client.auth.resetPasswordForEmail(send.elements.email.value.trim(), {
      redirectTo: new URL("reset-password.html", location.href).href,
    });
    if (error) throw error;
    send.reset();
    notice("If this email has an account, check your inbox for the reset link.");
  });

  submit(change, async () => {
    if (change.hidden) return;
    const { error } = await client.auth.updateUser({ password: change.elements.password.value });
    if (error) throw error;
    change.reset();
    change.hidden = true;
    await client.auth.signOut({ scope: "local" });
    sessionStorage.removeItem("campusfind-live-account");
    sessionStorage.removeItem("campusfind-demo-mode");
    history.replaceState(null, "", location.pathname);
    notice("Password updated. Use your new password to sign in.");
  });
})();
