(() => {
  const target = document.querySelector(".account-actions, .portal-header .portal-account");
  const config = window.campusSupabase;
  if (!target || !config || !window.supabase || location.protocol === "file:") return;

  const roles = {
    student: "Student",
    main_admin: "Main Admin",
    security_official: "Security Officer",
  };
  const client = window.campusClient ??= window.supabase.createClient(config.url, config.publishableKey);

  const element = (tag, text, className) => {
    const item = document.createElement(tag);
    if (text) item.textContent = text;
    if (className) item.className = className;
    return item;
  };

  async function render() {
    if (sessionStorage.getItem("campusfind-demo-mode") === "yes") return;
    const { data: identity, error: identityError } = await client.auth.getUser();
    if (identityError || !identity?.user) return;
    const { data: account, error } = await client.from("campus_profiles").select("role").single();
    if (error || !roles[account?.role]) return;

    const role = roles[account.role];
    const menu = element("details", null, "profile-menu");
    const toggle = element("summary", null, "profile-toggle");
    const avatar = element("span", role.split(" ").map((word) => word[0]).slice(0, 2).join(""), "profile-avatar");
    avatar.setAttribute("aria-hidden", "true");
    toggle.append(avatar, element("span", "Profile"));

    const panel = element("div", null, "profile-panel");
    const info = element("div", null, "profile-identity");
    info.append(element("strong", role), element("p", identity.user.email || "", "hint"));
    const dashboard = element("a", account.role === "student" ? "Student Dashboard" : "Official Dashboard");
    dashboard.href = account.role === "student" ? "dashboard.html" : "staff.html";
    if (location.pathname.split("/").pop() === dashboard.getAttribute("href")) {
      dashboard.setAttribute("aria-current", "page");
    }
    const editMobile = element("a", "Change Mobile Number");
    editMobile.href = "profile.html";
    if (location.pathname.split("/").pop() === "profile.html") editMobile.setAttribute("aria-current", "page");
    const signOut = element("button", "Sign Out");
    signOut.type = "button";
    const status = element("p", null, "profile-status");
    status.setAttribute("role", "status");

    signOut.addEventListener("click", async () => {
      signOut.disabled = true;
      status.textContent = "";
      try {
        const { error: signOutError } = await client.auth.signOut({ scope: "local" });
        if (signOutError) throw signOutError;
        sessionStorage.removeItem("campusfind-live-account");
        sessionStorage.removeItem("campusfind-demo-mode");
        location.assign("index.html");
      } catch {
        status.textContent = "Could not sign out. Try again.";
        signOut.disabled = false;
      }
    });
    menu.addEventListener("keydown", (event) => {
      if (event.key === "Escape" && menu.open) {
        menu.open = false;
        toggle.focus();
      }
    });
    document.addEventListener("click", (event) => {
      if (menu.open && !menu.contains(event.target)) menu.open = false;
    });
    panel.append(info, dashboard, editMobile, signOut, status);
    menu.append(toggle, panel);
    target.replaceChildren(menu);
  }

  render().catch(() => {});
})();
