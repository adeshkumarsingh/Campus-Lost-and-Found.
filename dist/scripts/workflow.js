(() => {
  if (window.campusSupabase?.production) return;
  const storageKey = "campusfind-workflow-v1";
  const page = location.pathname.split("/").pop() || "index.html";
  const main = document.querySelector("main");
  const reports = document.querySelector("form");
  if (["search.html", "lost-listings.html", "report-lost.html", "report-found.html", "claim.html", "cctv-review.html"].includes(page)) return;
  if (["dashboard.html", "staff.html"].includes(page) && sessionStorage.getItem("campusfind-demo-mode") !== "yes") return;

  if (!["login.html", "signup.html", "admin-login.html"].includes(page) &&
      sessionStorage.getItem("campusfind-live-account")) {
    if (!["dashboard.html", "staff.html", "index.html"].includes(page)) {
      const status = document.createElement("p");
      status.className = "notice";
      status.textContent = "This workflow is not connected to live accounts yet.";
      main.prepend(status);
    }
    return;
  }

  const read = () => JSON.parse(localStorage.getItem(storageKey) || '{"items":[],"claims":[],"role":null}');
  const update = (change) => {
    const data = read();
    change(data);
    localStorage.setItem(storageKey, JSON.stringify(data));
  };
  const go = (url) => location.assign(url);
  const id = (prefix) => prefix + "-" + crypto.randomUUID().slice(0, 8).toUpperCase();

  function element(tag, content, className) {
    const node = document.createElement(tag);
    if (content) node.textContent = content;
    if (className) node.className = className;
    return node;
  }

  function action(label, handler) {
    const button = element("button", label, "button secondary");
    button.type = "button";
    button.addEventListener("click", handler);
    return button;
  }

  function link(label, url) {
    const anchor = element("a", label, "button secondary");
    anchor.href = url;
    return anchor;
  }

  function card(container, title, description) {
    const section = element("section", null, "panel record");
    section.append(element("h3", title), element("p", description));
    container.append(section);
    return section;
  }

  function feedback(text) {
    const node = document.querySelector("#workflow-message");
    node.textContent = text;
  }

  function authorize(role) {
    if (read().role === role) return true;
    feedback(role === "student" ? "Open a demo student session to use this form." : "Open a demo Security Officer session to manage this queue.");
    return false;
  }

  function connect(form, handler) {
    form.querySelector("[type=submit]").disabled = false;
    form.addEventListener("submit", (event) => {
      event.preventDefault();
      handler(Object.fromEntries(new FormData(form)));
    });
  }

  function renderList(container, list, empty, render) {
    container.replaceChildren();
    if (!list.length) container.append(element("p", empty, "notice"));
    list.forEach((entry) => render(container, entry));
  }

  function updateAndRefresh(change) {
    update(change);
    location.reload();
  }

  try {
    read();
  } catch {
    main.prepend(element("p", "Local demo storage is unavailable. Open CampusFind through the local HTTP server.", "notice"));
    return;
  }

  const banner = element("div", null, "demo-bar");
  const message = element("p", null);
  message.id = "workflow-message";
  message.setAttribute("role", "status");
  const demoRole = read().role;
  const role = ["student", "main", "security"].includes(demoRole) ? demoRole : null;
  const lead = element("p", role ? "Local demo · " + { student: "Student", main: "Main Admin", security: "Security Officer" }[role] : "Local demo · use sample data only");
  banner.append(lead, message);
  if (role) banner.append(action("End demo session", () => { update((state) => { state.role = null; }); sessionStorage.removeItem("campusfind-demo-mode"); go("index.html"); }));
  main.prepend(banner);

  if (page === "login.html" || page === "admin-login.html") {
    reports.querySelectorAll("input").forEach((input) => { input.disabled = true; });
    const controls = element("div", null, "actions");
    if (page === "admin-login.html") {
      const demo = document.querySelector("#official-demo");
      demo.hidden = false;
      demo.append(controls);
    } else {
      const hint = element("p", "The button below opens a sample student session.", "notice");
      reports.closest(".panel").prepend(hint, controls);
    }
    const options = page === "login.html" ? [["student", "Try Student workspace", "dashboard.html"]] : [
      ["main", "Try Main Admin", "staff.html"], ["security", "Try Security Officer", "staff.html"]
    ];
    options.forEach(([key, label, url]) => controls.append(action(label, () => { sessionStorage.removeItem("campusfind-live-account"); sessionStorage.setItem("campusfind-demo-mode", "yes"); update((state) => { state.role = key; }); go(url); })));
    return;
  }

  if (page === "dashboard.html") {
    if (!authorize("student")) { document.querySelector(".tile-grid").before(link("Open Student Login", "login.html")); return; }
    document.querySelector("#dashboard-data-notice").textContent = "Showing sample records saved in this browser.";
    const data = read();
    const lost = document.querySelector("#student-lost-reports");
    const found = document.querySelector("#student-found-reports");
    const claims = document.querySelector("#student-claims");
    const reviewPanel = document.querySelector("#student-university-review");
    const reviewList = element("div", null, "record-grid");
    reviewPanel.append(reviewList);
    renderList(reviewList, data.reviewRequests || [], "No demo review requests yet.", (target, request) =>
      card(target, request.item, request.id + " · " + request.status)
    );
    const myReports = data.items.filter((item) => item.finder === "DEMO-STUDENT");
    const renderReport = (target, item) => card(target, item.title, item.id + " · " + item.status);
    renderList(lost, myReports.filter((item) => item.kind === "lost"), "No demo lost reports yet.", renderReport);
    renderList(found, myReports.filter((item) => item.kind === "found"), "No demo found reports yet.", renderReport);
    renderList(claims, data.claims, "No demo claims yet.", (target, claim) => card(target, data.items.find((item) => item.id === claim.item)?.title || claim.item, claim.id + " · " + claim.status));
  }

  if (page === "staff.html") {
    if (!role || role === "student") return;
    const staffRole = role === "security" ? "security_official" : "main_admin";
    document.querySelector("#staff-workspace-title").textContent =
      role === "security" ? "Security Officer Dashboard" : "Main Admin Dashboard";
    document.querySelector("#staff-workspace-description").textContent = "Sample workspace for the selected staff role.";
    document.querySelectorAll("[data-staff-role]").forEach((section) => {
      section.hidden = section.dataset.staffRole !== staffRole;
    });
    document.querySelector("#office-notice").textContent = "Sample staff workspace. Official account roles and audit records require Supabase.";
    document.querySelector("#office-sign-in").hidden = true;
    const intake = document.querySelector("#deposit-intake");
    const review = document.querySelector("#claim-review");
    const handover = document.querySelector("#handover-queue");
    const data = read();
    const deposits = data.items.filter((item) => item.status === "Awaiting deposit");
    const claims = data.claims.filter((claim) => claim.status === "Under review");
    const pickups = data.claims.filter((claim) => claim.status === "Ready for pickup");
    document.querySelector("#deposit-count").textContent = deposits.length;
    document.querySelector("#callback-count").textContent = deposits.filter((item) => item.contact_requested).length;
    document.querySelector("#claim-count").textContent = claims.length;
    document.querySelector("#pickup-count").textContent = pickups.length;
    document.querySelector("#office-summary").hidden = role !== "security";
    if (role === "security") {
      intake.append(link("Create found report", "report-found.html"));
      const intakeList = element("div", null, "record-grid");
      intake.append(intakeList);
      renderList(intakeList, deposits, "No items awaiting deposit.", (target, item) => {
        card(target, item.title, item.id + " · Finder " + item.finder).append(action("Confirm deposit", () => updateAndRefresh((state) => {
          state.items.find((entry) => entry.id === item.id).status = "In custody";
        })));
      });
    }
    if (role === "security") {
      const reviewList = element("div", null, "record-grid");
      review.append(reviewList);
      renderList(reviewList, claims, "No claims awaiting review.", (target, claim) => {
        const row = card(target, data.items.find((item) => item.id === claim.item)?.title, claim.id + " · " + claim.item);
        const mark = (status) => updateAndRefresh((state) => {
          state.claims.find((entry) => entry.id === claim.id).status = status;
        });
        row.append(action("Mark physical proof verified", () => mark("Ready for pickup")), action("Reject claim", () => mark("Rejected")));
      });
    }
    if (role === "security") {
      const requestList = element("div", null, "record-grid");
      document.querySelector("#university-requests").append(requestList);
      renderList(requestList, data.reviewRequests || [], "No demo university requests yet.", (target, request) => {
        const row = card(target, request.item, request.id + " · " + request.incident + " · " + request.status);
        row.append(
          element("p", request.location + " · " + request.date + " · " + request.time),
          element("p", "Incident: " + request.details),
          element("p", "Reason for review: " + request.reason)
        );
        if (request.reference) row.append(element("p", "Lost report: " + request.reference));
        if (request.status === "Awaiting screening") {
          const setStatus = (status) => updateAndRefresh((state) => {
            state.reviewRequests.find((entry) => entry.id === request.id).status = status;
          });
          row.append(
            action("Record manual outcome", () => setStatus("Manual review complete (demo)")),
            action("Mark ineligible", () => setStatus("Ineligible"))
          );
        }
      });
    }
    if (role === "security") {
      const handoverList = element("div", null, "record-grid");
      handover.append(handoverList);
      renderList(handoverList, pickups, "No verified claims ready for pickup.", (target, claim) => {
        card(target, data.items.find((item) => item.id === claim.item)?.title, claim.id).append(action("Record handover", () => updateAndRefresh((state) => {
          state.items.find((item) => item.id === claim.item).status = "Returned";
          state.claims.filter((entry) => entry.item === claim.item && ["Under review", "Ready for pickup"].includes(entry.status)).forEach((entry) => {
            entry.status = entry.id === claim.id ? "Returned" : "Closed";
          });
        })));
      });
    }
  }
})();