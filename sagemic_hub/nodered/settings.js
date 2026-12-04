// Node-RED settings for the SageMic hub (installed by setup_hub.sh to
// /opt/sagemic-hub/nodered/settings.js, with __ADMIN_HASH__ and __PAGE_HASH__ filled in).
// Change the passwords with:  sudo bash setup_hub.sh password editor   (or: password page)
module.exports = {
    flowFile: "flows.json",
    flowFilePretty: true,
    // The MQTT login is written by setup_hub.sh to flows_cred.json (readable
    // only by Node-RED's user), so it is kept as plain JSON rather than encrypted.
    credentialSecret: false,
    uiPort: process.env.PORT || 1880,

    // Two different logins: the editor (admin) can change the hub and send
    // station updates; the control page (viewer) can only
    // look - every change on the control page asks for the admin password.
    adminAuth: {
        type: "credentials",
        users: [{ username: "admin", password: "__ADMIN_HASH__", permissions: "*" }]
    },
    httpNodeAuth: { user: "viewer", pass: "__PAGE_HASH__" },

    // The control page (/sagemic/control) opens with the viewer login, but every
    // change asks for the editor (admin) password, checked here: the page only
    // learns yes or no, the hash stays in this file.
    functionGlobalContext: {
        sagemicCheckAdmin: (pw) => require("bcryptjs").compare(String(pw || ""), "__ADMIN_HASH__")
    },

    // Keep the station list (IP addresses, last status) across restarts;
    // "memory" is for short-lived things (control page logins, open requests)
    contextStorage: {
        default: { module: "localfilesystem" },
        memory: { module: "memory" }
    },

    // Function nodes may load Node's built-in modules (crypto for update
    // signatures, fs for saving clips safely)
    functionExternalModules: true,
    functionTimeout: 0,

    logging: { console: { level: "info", metrics: false, audit: false } },
    editorTheme: {
        projects: { enabled: false },
        page: { title: "SageMic hub" },
        // click "SageMic hub" at the top left of the editor -> the control page
        header: { title: "SageMic hub", url: "/sagemic/control" }
    },
    exportGlobalContextKeys: false
};
