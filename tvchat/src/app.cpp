// app.cpp - the application: menus, status line, the chat poll and its
// broadcasts.  The desktop, the palette and the Window list are TTvApp's
// (tvcommon); the chat window and the Chat menu are chatwin.cpp's.
#include "app.h"

namespace
{
// The menu bar, with the Chat menu's items greyed by hand: tvision only
// tracks commands 0-255 (cmChat* are 2100+) and resets every item's
// disabled flag whenever the command set changes.  Greying before and after
// each event the bar sees keeps the flags right whenever a menu opens.
class TVChatMenuBar : public TMenuBar
{
public:
    TVChatMenuBar(const TRect &r, TSubMenu &m) : TMenuBar(r, m) {}
    void handleEvent(TEvent &e) override
    {
        chatMenuGrey();
        TMenuBar::handleEvent(e);
        chatMenuGrey();
    }
};

// The status line, with a quiet "N new" at its right end while
// conversations hold unread messages (never a box).
class TVChatStatusLine : public TStatusLine
{
public:
    TVChatStatusLine(const TRect &r, TStatusDef &d) : TStatusLine(r, d) {}
    void draw() override
    {
        TStatusLine::draw();
        int n = chatOn() ? ChatClient::instance().unreadTotal() : 0;
        if (n <= 0)
            return;
        std::string s = " " + std::to_string(n) + " new ";
        int w = (int)s.size();
        if (w >= size.x)
            return;
        TDrawBuffer b;
        b.moveStr(0, s, getColor(1));
        writeLine(size.x - w, 0, w, 1, b);
    }
};
} // namespace

TVChatApp::TVChatApp()
    : TProgInit(&TVChatApp::initStatusLine,
                &TVChatApp::initMenuBar,
                &TTvApp::initDeskTop)
{
    // (the clipboard, Find dialogs and greyed edit commands: TTvApp)
    // no tvchat.conf: no co-process; the window says why
    if (ChatClient::configured() && ChatClient::instance().start())
        ticks.push_back({cmChatEvents, []
                         { return ChatClient::instance().pollIntervalMs(); },
                         std::chrono::steady_clock::now()});
    chatMenuRebuild(); // the accounts, or why there is no chat
    openChatWindow();
}

TMenuBar *TVChatApp::initMenuBar(TRect r)
{
    r.b.y = r.a.y + 1;
    return new TVChatMenuBar(r,
                        *new TSubMenu("~F~ile", kbAltF) +
                            *new TMenuItem("~F~loyd, the assistant...", cmFloyd, kbF7, hcNoContext, "F7") +
                            tvContactsItem() +
                            tvConfigItem() +
                            tvReloadItem() +
                            tvExitItem() +
                            chatSubMenu() +
                            *new TSubMenu("~E~dit", kbAltE) +
                            *new TMenuItem("~C~opy", cmCopy, kbCtrlIns, hcNoContext, "Ctrl-Ins") +
                            *new TMenuItem("~P~aste", cmPaste, kbShiftIns, hcNoContext, "Shift-Ins") +
                            newLine() +
                            tvFindItems(false) +
                            *new TSubMenu("~V~iew", kbAltV) +
                            *new TMenuItem("~T~alk view: classic / IRC", cmChatTalkView, kbCtrlT, hcNoContext, "Ctrl-T") +
                            newLine() +
                            *new TMenuItem("~W~rap long lines", cmToggleWrap, kbNoKey, hcNoContext) +
                            tvWindowMenu() +
                            tvHelpMenu());
}

TStatusLine *TVChatApp::initStatusLine(TRect r)
{
    r.a.y = r.b.y - 1;
    return new TVChatStatusLine(r,
                           // hints only: cmChatOff does nothing
                           tvStatusDef(*new TStatusDef(0, 0xFFFF) +
                                       *new TStatusItem("~Tab~ Pane", kbNoKey, cmChatOff) +
                                       *new TStatusItem("~Enter~ Send", kbNoKey, cmChatOff) +
                                       *new TStatusItem("~PgUp~ Older", kbNoKey, cmChatOff)));
}

void TVChatApp::post(ushort command)
{
    TEvent ev;
    ev.what = evCommand;
    ev.message.command = command;
    ev.message.infoPtr = nullptr;
    putEvent(ev);
}

void TVChatApp::idle()
{
    TTvApp::idle();
    // Nothing is posted while a menu or a dialog is up (tvmail bug #44):
    // any command ends a tvision menu, so the 250 ms poll shut every menu at
    // once, and a dialog swallows what it does not know.  Events wait in
    // the backend's queue until the next `events --after`.
    if (TopView() != this)
        return;
    auto now = std::chrono::steady_clock::now();
    for (IdleTick &t : ticks)
    {
        int ms = t.intervalMs();
        if (ms > 0 && now - t.last >= std::chrono::milliseconds(ms))
        {
            t.last = now;
            post(t.command);
            return;
        }
    }
}

// A message that just arrived and is not yet in front of the user: in another
// conversation, with the chat window behind something else, or in the one
// shown while the user has not touched a key for [ui] idle seconds (default 60;
// 0 = never).  Own lines, notices and replayed history (flags s, n, r) never
// count.  One toast per conversation every few seconds, so a busy channel does not
// pile them up.
static void toastNewMessage(const ChatClient &cc, const ChatEvent &ev)
{
    const std::vector<std::string> &f = ev.fields;
    if (f.size() < 8 || f[6].find_first_of("snr") != std::string::npos)
        return;
    const std::string &conv = f[2];
    static int idleLimit = -1;
    if (idleLimit < 0)
    {
        std::string v = confValue(ChatClient::confPath(), "ui", "idle");
        idleLimit = v.empty() ? 60 : std::max(0, std::atoi(v.c_str()));
    }
    if (chatWatchedConv() == conv && (idleLimit == 0 || idleSeconds() < idleLimit))
        return;
    static std::map<std::string, std::chrono::steady_clock::time_point> last;
    auto now = std::chrono::steady_clock::now();
    auto it = last.find(conv);
    if (it != last.end() && now - it->second < std::chrono::seconds(5))
        return;
    last[conv] = now;
    auto c = cc.convs().find(conv);
    std::string title = c != cc.convs().end() && !c->second.title.empty() ? c->second.title : conv;
    std::string who = f[5].empty() ? f[4] : f[5];
    std::string said = title + ": " + (who.empty() || who == title ? std::string() : who + ": ") + f[7];
    notifyAlert(said);
    // someone writing to you, not a channel's chatter: tvmail's user may be looking there
    if (c != cc.convs().end() && c->second.kind == "direct")
        spoolSend(noteInfo, said, 600, true);
}

// Poll tvchat-backend and hand each event to every window as a broadcast;
// a restarted backend is announced first, so the windows re-read.
void TVChatApp::chatEvents()
{
    ChatClient &cc = ChatClient::instance();
    int unread = cc.unreadTotal();
    bool reset = false;
    std::vector<ChatEvent> evs = cc.poll(reset);
    bool accounts = reset; // the Chat menu lists the accounts and their states
    if (reset)
        message(deskTop, evBroadcast, cmChatReset, nullptr);
    bool invited = false, shared = false;
    for (const ChatEvent &ev : evs)
    {
        accounts = accounts || ev.fields[0] == "state" || ev.fields[0] == "invite" || ev.fields[0] == "share";
        if (ev.fields[0] == "state" && ev.fields.size() > 3 && ev.fields[2] == "error" && !ev.fields[3].empty())
        { // a connection that failed: say so and why, instead of only "Err" in the list
            std::string who = ev.fields[1];
            for (const ChatAccount &a : cc.accounts())
                if (a.id == ev.fields[1])
                    who = a.display;
            notify(who + ": " + ev.fields[3], noteError);
        }
        if (ev.fields[0] == "share" && ev.fields.size() > 2) // tvmail asks to say something in chat: asked below
            shared = true;
        if (ev.fields[0] == "invite" && ev.fields.size() > 2) // an invitation to answer in tvchat
            spoolSend(noteInfo, ev.fields[2] + " invites you - tvchat: Chat > Pending...", 3600, true);
        invited = invited || ev.fields[0] == "invite";
        if (ev.fields[0] == "notice" && ev.fields.size() > 1) // e.g. tvmail asked for a chat
            notify(ev.fields[1]);
        if (ev.fields[0] == "msg")
            toastNewMessage(cc, ev);
        message(deskTop, evBroadcast, cmChatEvent, (void *)&ev);
    }
    if (accounts)
        chatMenuRebuild();
    if (invited)
        message(this, evCommand, cmChatAcceptInvite, nullptr); // asks; Chat > Pending... asks again
    if (shared)
        message(this, evCommand, cmChatShares, nullptr);       // Send / Discard / Later; Chat > Pending... too
    if (cc.unreadTotal() != unread && statusLine && !gFlashTimer)
        statusLine->drawView(); // "N new"
}

// File > Edit configuration...: tvchat.conf in an editor window.  F9 checks the text with
// `tvchat-backend check-config` (nothing is connected); F8 checks, saves and tells the
// running backend to use it (`reload-config`: accounts untouched by the edit keep their
// connections), or starts it if there was no config before.
void TVChatApp::editConfig()
{
    ConfigSpec spec;
    spec.title = "tvchat.conf";
    spec.path = ChatClient::confPath();
    for (const char *p : {"/usr/local/share/doc/tvchat/tvchat.conf.example", "/usr/share/doc/tvchat/tvchat.conf.example"})
    {
        spec.sample = slurp(p);
        if (!spec.sample.empty())
            break;
    }
    if (spec.sample.empty())
        spec.sample = "# tvchat configuration (read by tvchat-backend). NO PASSWORDS HERE:\n"
                      "# ~/.mu-tickets or $TVCHAT_PASS_<ACCOUNT>.  See man tvchat-backend.\n\n"
                      "[chat]\n#autoconnect = libera\n\n[account:libera]\nprotocol = irc\nhost = irc.libera.chat\n"
                      "nick = yournick\n";
    spec.verify = [](const std::string &file, std::string &report)
    {
        std::string out = shCapture("tvchat-backend check-config " + shq(file) + " 2>&1; echo \"rc=$?\"");
        size_t at = out.rfind("rc=");
        int rc = at == std::string::npos ? 1 : atoi(out.c_str() + at + 3);
        report = at == std::string::npos ? out : out.substr(0, at);
        return rc == 0;
    };
    spec.apply = [this](std::string &msg)
    {
        ChatClient &cc = ChatClient::instance();
        if (cc.started())
        {
            std::string body;
            int st = -1;
            if (!cc.request("reload-config", body, st))
            {
                msg = "tvchat-backend is not answering.";
                return false;
            }
            if (st != 0)
            {
                msg = body;
                return false;
            }
            msg = "Applied: " + body.substr(0, body.find('\n'));
        }
        else if (!cc.start())
        {
            msg = "tvchat-backend would not start with this file.";
            return false;
        }
        else
            msg = "Applied: tvchat-backend started";
        cc.resync();
        message(deskTop, evBroadcast, cmChatReset, nullptr);
        chatMenuRebuild();
        return true;
    };
    openConfigWindow(deskTop, spec);
}

void TVChatApp::aboutBox()
{
    tvAboutBox(deskTop, "tvchat", TVCHAT_VERSION,
               "A Turbo Vision chat client:\nIRC (with IRCv3), talk(1) and Delta Chat.",
               "Plumbing: tvchat-backend.");
}

void TVChatApp::handleEvent(TEvent &e)
{
    TTvApp::handleEvent(e); // the flash timer, Window > List
    if (e.what != evCommand)
        return;
    if (chatCommand(e.message.command))
    {
        clearEvent(e);
        return;
    }
    switch (e.message.command)
    {
    case cmChatEvents:
        chatEvents();
        break;
    case cmReload: // File > Reload: the windows re-read the backend's state
        if (chatOn())
        {
            message(deskTop, evBroadcast, cmChatReset, nullptr);
            chatMenuRebuild();
        }
        break;
    case cmShowHelp:
    {
        TRect r = deskTop->getExtent();
        r.grow(-4, -2);
        deskTop->insert(newHelpWindow(r));
        break;
    }
    case cmAboutBox:
        aboutBox();
        break;
    case cmEditConfig:
        editConfig();
        break;
    default:
        return;
    }
    clearEvent(e);
}
