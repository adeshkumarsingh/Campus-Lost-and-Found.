(() => {
  const page = location.pathname.split("/").pop();
  const mode = { "login.html": "student", "signup.html": "signup", "admin-login.html": "official" }[page];
  const marker = "campusfind-live-account";
  const labels = { student: "Student", main_admin: "Main Admin", security_official: "Security Officer" };
  if (!mode && sessionStorage.getItem("campusfind-demo-mode") === "yes") return;

  const main = document.querySelector("main");
  const status = document.createElement("p");
  status.className = "notice";
  status.setAttribute("role", "status");
  const config = window.campusSupabase;
  if (!window.supabase || !config) {
    status.textContent = "Authentication could not load. Reload with an internet connection.";
    main.prepend(status);
    return;
  }
  const client = window.campusClient ??= window.supabase.createClient(config.url, config.publishableKey);

  async function profile() {
    const { data, error } = await client.from("campus_profiles")
      .select("role,mobile,registration_number").single();
    if (error) throw new Error("Your account profile is unavailable. Students need a confirmed university email. Officials need a confirmed account and an assigned role.");
    return data;
  }

  async function requireUniversityEmail(email) {
    const domain = email.split("@").pop().trim().toLowerCase();
    const { data, error } = await client.from("campus_email_domains").select("domain").eq("domain", domain).maybeSingle();
    if (error) throw new Error("University email verification is not configured yet. Contact the CampusFind administrator.");
    if (!data) throw new Error("Use an email issued by your university.");
  }

  async function signedIn(expected) {
    try {
      const account = await profile();
      if (!labels[account.role] || (expected === "student" && account.role !== "student") ||
          (expected === "official" && account.role === "student")) {
        throw new Error("This account belongs to a different sign-in option.");
      }
      if (expected === "student" && (!account.mobile || !account.registration_number)) {
        throw new Error("This account is missing student registration details.");
      }
      sessionStorage.removeItem("campusfind-demo-mode");
      sessionStorage.setItem(marker, "yes");
      location.assign(account.role === "student" ? "dashboard.html" : "staff.html");
    } catch (error) {
      await client.auth.signOut({ scope: "local" });
      sessionStorage.removeItem(marker);
      throw error;
    }
  }

  if (!mode) {
    main.prepend(status);
    if (page === "staff.html") {
      document.querySelector("#office-sign-in").hidden = true;
      document.querySelector("#office-notice").hidden = true;
    }
    status.textContent = "Checking your account…";
    client.auth.getUser().then(async ({ data, error }) => {
      if (error || !data.user) {
        sessionStorage.removeItem(marker);
        status.remove();
        if (page === "staff.html") {
          document.querySelector("#office-sign-in").hidden = false;
          document.querySelector("#office-notice").hidden = false;
        } else {
          const notice = document.querySelector("#dashboard-data-notice");
          const link = document.createElement("a");
          link.href = "login.html";
          link.textContent = " Sign in";
          notice.append(link);
        }
        return;
      }
      const account = await profile();
      if ((page === "staff.html") !== (account.role !== "student")) {
        location.replace(account.role === "student" ? "dashboard.html" : "staff.html");
        return;
      }
      sessionStorage.setItem(marker, "yes");
      status.textContent = labels[account.role] ? "Signed in as " + labels[account.role] + "." : "This account needs a supported staff role.";
      const exit = document.createElement("button");
      exit.type = "button";
      exit.className = "button secondary";
      exit.textContent = "Sign out";
      exit.addEventListener("click", async () => {
        exit.disabled = true;
        try {
          const { error: signOutError } = await client.auth.signOut({ scope: "local" });
          if (signOutError) throw signOutError;
          sessionStorage.removeItem(marker);
          location.assign("index.html");
        } catch {
          status.textContent = "Could not end this session. Try again.";
          exit.disabled = false;
        }
      });
      status.after(exit);
    }).catch((error) => { status.textContent = error.message; });
    return;
  }

  if (location.protocol === "file:") {
    status.textContent = "Open CampusFind through the local HTTP server to sign in or create an account.";
    main.prepend(status);
    return;
  }

  const form = document.querySelector("form");
  form.prepend(status);
  status.hidden = true;
  form.querySelectorAll("fieldset, input, button").forEach((field) => { field.disabled = false; });
  const button = form.querySelector("button[type=submit]");
  form.addEventListener("submit", async (event) => {
    event.preventDefault();
    const values = Object.fromEntries(new FormData(form));
    status.hidden = false;
    status.textContent = mode === "signup" ? "Creating your account…" : "Signing in…";
    button.disabled = true;
    try {
      if (mode === "signup") {
        const mobile = values.mobile.replace(/[\s()+-]/g, "");
        const registrationNumber = values.registration_number.trim().toUpperCase();
        if (!/^[0-9]{10,15}$/.test(mobile)) throw new Error("Enter a mobile number with 10 to 15 digits.");
        if (!/^[A-Z0-9][A-Z0-9/_-]{1,39}$/.test(registrationNumber)) {
          throw new Error("Enter a valid registration number using letters, digits, dashes, underscores or slashes.");
        }
        const email = values.email.trim();
        await requireUniversityEmail(email);
        const { data, error } = await client.auth.signUp({
          email, password: values.password,
          options: {
            data: { campus_student: true, mobile, registration_number: registrationNumber },
            emailRedirectTo: new URL("login.html", location.href).href,
          },
        });
        if (error) {
          if (error.code === "unexpected_failure") throw new Error("Account creation failed. Confirm the account migration is installed and your registration details are available.");
          throw error;
        }
        if (data.session) { await signedIn("student"); return; }
        form.reset();
        status.textContent = "Check your email for a confirmation link, then return to Student Sign In.";
        return;
      }
      const identifier = (values.identifier || values.email).trim();
      if (mode === "official" || identifier.includes("@")) {
        if (mode === "student") await requireUniversityEmail(identifier);
        const { error } = await client.auth.signInWithPassword({ email: identifier, password: values.password });
        if (error) throw error;
      } else {
        const { data, error } = await client.functions.invoke("student-login", {
          body: { identifier, password: values.password },
        });
        if (error || !data?.access_token) throw new Error("Could not sign in with that mobile or registration number. Check your details or try email.");
        const { error: sessionError } = await client.auth.setSession(data);
        if (sessionError) throw sessionError;
      }
      await signedIn(mode);
    } catch (error) {
      status.textContent = error.message || "Something went wrong. Please try again.";
    } finally {
      button.disabled = false;
    }
  });
})();
