(() => {
  const page = location.pathname.split("/").pop();
  const config = window.campusSupabase;
  if (!config || !window.supabase || sessionStorage.getItem("campusfind-demo-mode") === "yes") return;
  const client = window.campusClient ??= window.supabase.createClient(config.url, config.publishableKey);
  const status = document.querySelector("#campus-feature-status");
  const labels = { screening: "Awaiting screening", forwarded: "Forwarded", ineligible: "Ineligible", closed: "Closed" };

  function element(tag, value, className) {
    const node = document.createElement(tag);
    if (value) node.textContent = value;
    if (className) node.className = className;
    return node;
  }

  function alert(message) {
    status.hidden = false;
    status.textContent = message;
  }

  function errorText(error) {
    return error?.code === "PGRST202" ? "Run the latest CampusFind database migration to enable this feature." :
      error?.message || "This section could not be loaded.";
  }

  async function rpc(name, args) {
    const { data, error } = await client.rpc(name, args);
    if (error) throw error;
    return data;
  }

  function action(label, submit, look = "secondary") {
    const button = element("button", label, "button " + look);
    button.type = "button";
    button.addEventListener("click", async () => {
      button.disabled = true;
      try { await submit(); } catch (error) { alert(errorText(error)); }
      finally { button.disabled = false; }
    });
    return button;
  }

  function entry(list, heading, text) {
    const article = element("article", null, "panel record");
    article.append(element("h3", heading));
    if (text) article.append(element("p", text));
    list.append(article);
    return article;
  }

  async function section(id, load) {
    const target = document.getElementById(id);
    if (!target) return;
    try { await load(target); }
    catch (error) { target.replaceChildren(element("p", errorText(error), "hint")); }
  }

  function reviewForm() {
    const form = document.querySelector("form");
    const button = form.querySelector("button[type=submit]");
    form.elements.reference.value = new URLSearchParams(location.search).get("report") || "";
    button.disabled = false;
    form.addEventListener("submit", async (event) => {
      event.preventDefault();
      const values = Object.fromEntries(new FormData(form));
      button.disabled = true;
      try {
        let reference = values.reference.trim();
        if (/^\d{6}$/.test(reference)) {
          const own = (await rpc("campus_my_reports")).filter(row => row.kind === "lost");
          const numbers = own.length ? await rpc("campus_report_numbers", { report_ids: own.map(row => row.id) }) : [];
          reference = numbers.find(row => String(row.report_number) === reference)?.id;
          if (!reference) throw new Error("Enter the six-digit number of one of your own lost reports.");
        } else if (reference && !/^[\da-f]{8}(?:-[\da-f]{4}){3}-[\da-f]{12}$/i.test(reference)) {
          throw new Error("Enter your six-digit Lost Report ID.");
        }
        const id = await rpc("campus_submit_review", {
          item_name: values.item, incident_type: values.incident, incident_location: values.location,
          occurred_on: values.date, occurred_at: values.time, incident_details: values.details,
          review_reason: values.reason, linked_report: reference || null, declared: values.confirmed === "yes",
        });
        sessionStorage.setItem("campusfind-review-receipt", id);
        location.assign("dashboard.html#student-university-review");
      } catch (error) { alert(errorText(error)); button.disabled = false; }
    });
  }

  async function studentReviews(list) {
    const rows = await rpc("campus_my_reviews");
    list.replaceChildren();
    if (!rows.length) list.append(element("p", "No review requests yet."));
    for (const row of rows) {
      const card = entry(list, row.item, labels[row.status] + " · " + row.id);
      if (row.student_update) card.append(element("p", row.student_update));
    }
  }

  async function staffReviews(list, role) {
    const rows = await rpc("campus_staff_reviews");
    const linkedIds = rows.map(row => row.lost_report).filter(Boolean);
    const references = linkedIds.length ? await rpc("campus_report_numbers", { report_ids: linkedIds }) : [];
    const numbers = new Map(references.map(row => [row.id, row.report_number]));
    list.replaceChildren();
    if (!rows.length) list.append(element("p", "No review requests for this university."));
    for (const row of rows) {
      const card = entry(list, row.item, labels[row.status] + " · " + row.incident);
      card.append(element("p", "Reference: " + row.id),
        element("p", [row.location, row.incident_date, row.time_window].join(" · ")),
        element("p", row.details), element("p", "Why review is requested: " + row.reason));
      if (numbers.has(row.lost_report)) card.append(element("p", "Lost Report ID: " + numbers.get(row.lost_report)));
      if (row.university_reference) card.append(element("p", "University reference: " + row.university_reference));
      if (row.student_update) card.append(element("p", "Student update: " + row.student_update));
      if (role !== "security_official" || !["screening","forwarded"].includes(row.status)) continue;

      const controls = element("div", null, "actions");
      const note = element("textarea");
      const noteId = "review-note-" + row.id;
      note.id = noteId;
      note.rows = 3;
      note.maxLength = 600;
      const label = element("label", row.status === "screening"
        ? "University reference or forwarding note" : "Outcome to share with the student");
      label.htmlFor = noteId;
      const update = async (state) => {
        if (!note.value.trim()) { note.focus(); throw new Error("Enter a short note before saving."); }
        await rpc("campus_set_review_status", { request_id: row.id, next_status: state, reference_or_note: note.value });
        await staffReviews(list, role);
        alert("University review updated.");
      };
      card.append(element("p", "Review footage in the university’s authorized CCTV system. Record only a brief student-facing outcome here. Keep footage, screenshots and other people’s identifying details in the university system.", "hint"));
      if (row.status === "screening") {
        controls.append(
          action("Forward to university", () => update("forwarded"), "primary"),
          action("Mark ineligible", () => update("ineligible"))
        );
      } else {
        controls.append(action("Record outcome and close", () => update("closed"), "primary"));
      }
      card.append(label, note, controls);
    }
  }

  async function notifications(list) {
    const rows = await rpc("campus_my_notifications");
    list.replaceChildren();
    if (!rows.length) list.append(element("p", "No notifications yet."));
    for (const row of rows) {
      const card = entry(list, row.message, new Date(row.created_at).toLocaleString("en-IN", { timeZone: "Asia/Kolkata" }));
      if (!row.read_at) card.append(action("Mark read", async () => {
        await rpc("campus_read_notification", { notification_id: row.id });
        await notifications(list);
      }));
    }
  }

  async function watchlist(list) {
    const [items, watched] = await Promise.all([rpc("campus_my_reports"), rpc("campus_my_watchlist")]);
    const active = new Set(watched);
    const lost = items.filter((row) => row.kind === "lost" && row.status === "open");
    list.replaceChildren();
    if (!lost.length) list.append(element("p", "File a lost report to start watching for similar items."));
    for (const row of lost) {
      const watching = active.has(row.id);
      const card = entry(list, row.title, watching ? "Watching for possible matches" : "Watch for items in the same category around your loss date.");
      const review = element("a", "Request university review", "button secondary");
      review.href = "cctv-review.html?report=" + encodeURIComponent(row.id);
      card.append(action(watching ? "Stop watching" : "Watch this report", async () => {
        await rpc("campus_set_watch", { report_key: row.id, enabled: !watching });
        await Promise.all([watchlist(list), section("student-notifications-list", notifications)]);
      }), review);
    }
  }

  function printCertificate(row, account, user) {
    const printable = document.getElementById("reward-certificate");
    printable.replaceChildren(
      element("p", account.campus_name),
      element("h1", "Semester Top Finder"),
      element("p", "Awarded to"),
      element("h2", user.email),
      element("p", row.semester + " · " + row.semester_points + " verified return points")
    );
    document.body.classList.add("printing-certificate");
    printable.hidden = false;
    try { window.print(); }
    finally { printable.hidden = true; document.body.classList.remove("printing-certificate"); }
  }

  async function rewards(list, account, user) {
    const [[wallet], vouchers, semesters] = await Promise.all([
      rpc("campus_my_wallet"), rpc("campus_my_vouchers"), rpc("campus_my_semester_recognition"),
    ]);
    list.replaceChildren();
    if (!wallet) { list.append(element("p", "Your reward wallet is unavailable.")); return; }
    const balance = entry(list, wallet.available_points + " points available", wallet.earned_points + " points earned from verified handovers. 1,000 points redeem for a ₹50 voucher.");
    if (wallet.vouchers_enabled && wallet.available_points >= 1000) {
      balance.append(action("Redeem ₹50 voucher (1,000 points)", async () => {
        if (!confirm("Use 1,000 points for one ₹50 campus voucher?")) return;
        await rpc("campus_redeem_voucher");
        await rewards(list, account, user);
        alert("Voucher added to your wallet.");
      }, "primary"));
    } else if (!wallet.vouchers_enabled) {
      balance.append(element("p", "Voucher redemption opens after your university approves the reward program."));
    }
    for (const voucher of vouchers) {
      entry(list, voucher.code, voucher.used_at ? "Used" : "₹50 voucher · Show this code at the authorized campus counter.");
    }
    for (const row of semesters) {
      const card = entry(list, row.semester, "Rank " + row.campus_rank + " · " + row.semester_points + " points earned");
      if (row.badge) card.append(element("p", row.badge));
      if (row.certificate_ready) card.append(action("Print semester certificate", () => printCertificate(row, account, user)));
    }
  }

  function voucherDesk() {
    const section = document.getElementById("staff-voucher-section");
    const form = document.getElementById("staff-voucher-form");
    section.hidden = false;
    const button = form.querySelector("button[type=submit]");
    button.disabled = false;
    form.addEventListener("submit", async (event) => {
      event.preventDefault();
      const code = form.elements.code.value.trim();
      if (!/^[0-9a-f]{16}$/i.test(code)) { alert("Enter the 16-character voucher code."); return; }
      if (!confirm("Mark this ₹50 voucher as used after accepting it at the counter?")) return;
      button.disabled = true;
      try {
        await rpc("campus_use_voucher", { voucher_code: code });
        form.reset();
        alert("Voucher marked as used.");
      } catch (error) { alert(errorText(error)); }
      finally { button.disabled = false; }
    });
  }

  function adminForm(id, task, success) {
    const form = document.getElementById(id);
    const button = form.querySelector("button[type=submit]");
    button.disabled = false;
    form.addEventListener("submit", async (event) => {
      event.preventDefault();
      const values = Object.fromEntries(new FormData(form));
      button.disabled = true;
      try { await task(values); alert(success); }
      catch (error) { alert(errorText(error)); }
      finally { button.disabled = false; }
    });
  }

  async function adminControls() {
    const root = document.getElementById("campus-admin-controls");
    root.hidden = false;
    const staffList = async (list) => {
      const rows = await rpc("campus_admin_staff");
      list.replaceChildren();
      for (const row of rows) entry(list, row.email, row.role.replaceAll("_", " "));
      if (!rows.length) list.append(element("p", "No staff are assigned yet."));
    };
    adminForm("campus-staff-form", async (values) => {
      await rpc("campus_admin_assign", { staff_email: values.email, staff_role: "security_official" });
      await section("campus-staff-list", staffList);
    }, "Staff access assigned.");
    adminForm("campus-semester-form", (values) => rpc("campus_admin_add_semester", {
      term_name: values.name, begins: values.starts, ends: values.ends, certificates: values.certificates === "on",
    }), "Semester settings saved.");
    await Promise.all([
      section("campus-staff-list", staffList),
      section("campus-stats-list", async (list) => {
        const [stats] = await rpc("campus_admin_stats");
        if (!stats) return;
        list.replaceChildren(
          element("p", stats.lost + " lost reports · " + stats.found + " found reports"),
          element("p", stats.returned + " returned · " + stats.pending_claims + " pending claims"),
          element("p", stats.average_recovery_hours === null ? "Average return time is unavailable until a return is recorded." : "Average return time: " + stats.average_recovery_hours + " hours.")
        );
      }),
      (async () => {
        const [settings] = await rpc("campus_admin_settings");
        if (!settings) return;
        document.getElementById("campus-security-phone").value = settings.security_phone || "";
        document.getElementById("campus-vouchers").checked = settings.vouchers_enabled;
        adminForm("campus-settings-form", (values) => rpc("campus_admin_save_settings", {
          phone: values.phone, vouchers: values.vouchers === "on",
        }), "Campus settings saved.");
      })().catch((error) => alert(errorText(error))),
    ]);
  }

  async function start() {
    const { data, error } = await client.auth.getUser();
    if (error || !data?.user) {
      if (page === "cctv-review.html") alert("Sign in with your university student account to submit a CCTV review request.");
      return;
    }
    const [account] = await rpc("campus_account_scope");
    if (!account) { if (page === "cctv-review.html") alert("Your verified account has no university assignment."); return; }

    if (page === "cctv-review.html") {
      if (account.account_role === "student") reviewForm();
      else alert("Use a student account to submit a university review request.");
    }
    if (page === "dashboard.html" && account.account_role === "student") {
      const receipt = sessionStorage.getItem("campusfind-review-receipt");
      if (receipt) {
        sessionStorage.removeItem("campusfind-review-receipt");
        alert("CCTV review request submitted. Reference: " + receipt);
      }
      await Promise.all([
        section("student-review-list", studentReviews),
        section("student-notifications-list", notifications),
        section("student-watchlist", watchlist),
        section("student-rewards", (list) => rewards(list, account, data.user)),
      ]);
      const refreshNotifications = () => {
        if (!document.hidden) section("student-notifications-list", notifications);
      };
      document.addEventListener("visibilitychange", refreshNotifications);
      setInterval(refreshNotifications, 20000);
    }
    if (page === "staff.html" && account.account_role !== "student") {
      document.getElementById("staff-notification-section").hidden = false;
      const loadNotifications = () => {
        if (!document.hidden) section("staff-notifications-list", notifications);
      };
      loadNotifications();
      setInterval(loadNotifications, 20000);
      document.addEventListener("visibilitychange", loadNotifications);
      if (account.account_role === "security_official") {
        voucherDesk();
        await section("staff-review-list", (list) => staffReviews(list, account.account_role));
      }
      if (account.account_role === "main_admin") await adminControls();
    }
  }
  start().catch((error) => { if (page === "cctv-review.html") alert(errorText(error)); });
})();
