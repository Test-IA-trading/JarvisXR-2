"""PC Jarvis: everything that runs without a network, a microphone or Ollama."""
import json
import math
import urllib.error
import urllib.request
from datetime import datetime

import pytest

from jarvis_pc import apps, internet, phrasing, research, wake
from jarvis_pc.brain import PC_COMMANDS, SentenceStreamer, clean, command_in, may_be_command, system_prompt
from jarvis_pc.claps import Detector
from jarvis_pc.core import JarvisCore
from jarvis_pc.memory import Memory
from jarvis_pc.router import Router
from jarvis_pc.server import JarvisServer

NOW = datetime(2026, 11, 25, 15, 40)


class FakeSettings:
    pairing_code = "TEST-CODE"
    port = 0
    internet = False
    city = ""

    def save(self):
        pass


class FakeBrain:
    last_tokens_per_second = 50.0

    def active_model(self):
        return "faux-modele"

    def ask(self, question, history=None, context=None, on_text=None, timeout=300, commands=None):
        if on_text:
            on_text("Bonjour.")
            on_text("Bonjour. Je suis Jarvis.")
        return "Bonjour. Je suis Jarvis."


class CommandBrain(FakeBrain):
    """Rewords every request into the same command, as Qwen does for free phrasing."""

    def __init__(self, reply):
        self.reply = reply
        self.asked = []

    def ask(self, question, history=None, context=None, on_text=None, timeout=300, commands=None):
        self.asked.append({"question": question, "commands": commands, "context": list(context or [])})
        reply = self.reply if commands else "Voici une vraie réponse."
        if on_text:
            on_text(reply[:4])
            on_text(reply)
        return reply


@pytest.fixture
def memory(tmp_path):
    return Memory(tmp_path / "memory.json")


@pytest.fixture
def router(memory):
    opened = []
    router = Router(memory, FakeSettings(), opener=opened.append, browser=opened.append)
    router.opened = opened
    return router


def spoken(router, phrase):
    answer = router.route(phrase, now=NOW)
    return answer.spoken if answer else None


def test_exact_answers_match_the_iphone(router):
    assert spoken(router, "Combien font 128 fois 46 ?") == "128 fois 46 égale 5888."
    assert spoken(router, "Intégrale de 0 à 1 de x au carré") == "L'intégrale de 0 à 1 de x² vaut 1/3, soit environ 0,333."
    assert spoken(router, "Convertis 10 miles en kilomètres") == "10 miles font 16,09 kilomètres."
    assert spoken(router, "Combien de jours avant Noël ?") == "Noël est dans 30 jours, le vendredi 25 décembre 2026."
    assert spoken(router, "Quelle heure est-il ?") == "Il est 15 h 40."
    assert spoken(router, "Quel jour sommes-nous ?") == "Nous sommes le mercredi 25 novembre 2026."


def test_name_and_notes_are_kept(router, memory):
    assert spoken(router, "Je m'appelle tony") == "Enchanté, Tony. Je m'en souviendrai."
    assert spoken(router, "Bonjour Jarvis") == "Bonjour Tony ! Je vous écoute."
    assert spoken(router, "Jarvis, souviens-toi que j'aime le café noir") == "C'est noté."
    assert memory.latest_notes() == ["j'aime le café noir"]
    assert "café noir" in spoken(router, "Qu'est-ce que tu sais sur moi ?")
    assert spoken(router, "Oublie mon prénom").startswith("C'est oublié")
    assert memory.name is None


def test_the_pc_opens_apps_sites_and_searches(router):
    assert spoken(router, "Ouvre Spotify") == "J'ouvre Spotify."
    assert spoken(router, "Ouvre YouTube") == "J'ouvre YouTube."
    assert spoken(router, "Cherche la recette des crêpes sur Internet") == "Je cherche « la recette des crêpes » sur Internet."
    assert router.opened[:2] == ["spotify:", "https://www.youtube.com"]
    assert router.opened[2].endswith("la%20recette%20des%20cr%C3%AApes")


def test_free_phrasing_becomes_the_commands_wording():
    """The owner's test (25/11): Jarvis understood only one wording per command."""
    cases = {
        "Est-ce que tu pourrais m'ouvrir YouTube, s'il te plaît ?": "ouvre-moi YouTube ?",
        "Jarvis, tu peux appeler maman ?": "appelle maman ?",
        "J'aimerais que tu appelles Paul": "appelle Paul",
        "Je voudrais que tu me rappelles d'acheter du pain": "rappelle-moi d'acheter du pain",
        "Tu peux me dire quelle heure il est ?": "quelle heure il est ?",
        "Je voudrais savoir quel temps il fait": "quel temps il fait",
        "Pourrais-tu me donner la météo ?": "donne-moi la météo ?",
        "Dis-moi ce qu'est l'arrêt Blanco": "qu'est-ce que l'arrêt Blanco",
        "Qu'est-ce que c'est, l'arrêt Blanco ?": "qu'est-ce que l'arrêt Blanco ?",
        "Tu connais l'arrêt Blanco ?": "parle-moi de l'arrêt Blanco ?",
        "Préviens Marie que je serai en retard": "dis à Marie que je serai en retard",
        "Envoie un texto à Paul pour lui dire que j'arrive": "envoie un message à Paul pour lui dire que j'arrive",
        "Va sur leboncoin.fr": "ouvre leboncoin.fr",
        "Tu peux te souvenir que je bois mon café noir ?": "souviens-toi que je bois mon café noir ?",
        "Ouvre YouTube, merci beaucoup !": "Ouvre YouTube !",
        "Euh, est-ce que tu peux mettre un minuteur de 10 minutes": "mets un minuteur de 10 minutes",
        "Tu peux m'appeler Tony": "appelle-moi Tony",
    }
    for said, routed in cases.items():
        assert phrasing.rewrite(said) == routed, said
    for unchanged in ["Pourquoi le ciel est-il bleu ?", "Je veux dormir", "Merci", "Non merci", "Bonjour Jarvis", "Jarvis",
                      "Tu connais mon nom ?", "Tu m'entends ?", "C'est quoi mon prénom ?", "Qu'est-ce que tu sais sur moi ?"]:
        assert phrasing.rewrite(unchanged) == unchanged, unchanged


def test_the_pc_opens_what_is_asked_however_it_is_said(router):
    for phrase in ["Ouvre You Tube", "ouvre youtube.com", "Ouvre la page YouTube", "Tu peux ouvrir YouTube ?", "Va sur YouTube",
                   "Est-ce que tu pourrais m'ouvrir YouTube s'il te plaît", "Lance le site de YouTube", "Mets YouTube", "Ouvre Youtub"]:
        router.opened.clear()
        assert spoken(router, phrase) == "J'ouvre YouTube.", phrase
        assert router.opened == ["https://www.youtube.com"], phrase
    assert spoken(router, "Ouvre l'application Spotify") == "J'ouvre Spotify."
    assert spoken(router, "Ouvre mes téléchargements") == "J'ouvre vos Téléchargements."
    assert spoken(router, "Ouvre Photoshop").startswith("Je ne trouve pas « Photoshop » parmi les applications du PC")
    assert router.opened[-1] == "https://duckduckgo.com/?q=%21ducky%20Photoshop"
    assert spoken(router, "Mets Lofi Girl sur YouTube") == "Je cherche « Lofi Girl » sur YouTube."
    assert router.opened[-1] == "https://www.youtube.com/results?search_query=Lofi%20Girl"
    assert router.route("Mets de la musique", now=NOW) is None, "for the brain"
    assert router.route("Ouvre le truc", now=NOW) is None


def test_the_start_menu_apps_are_found():
    catalog = apps.Catalog(loader=lambda: [("Microsoft Word", "Microsoft.Office.WINWORD.EXE.15"), ("WhatsApp", "WhatsAppDesktop!App"),
                                           ("Calculatrice", "Microsoft.WindowsCalculator!App")])
    assert catalog.find("Word") == ("Microsoft Word", "shell:AppsFolder\\Microsoft.Office.WINWORD.EXE.15")
    assert catalog.find("l'application WhatsApp") == ("WhatsApp", "shell:AppsFolder\\WhatsAppDesktop!App"), "the app before the site"
    assert catalog.find("la calculatrice") == ("la Calculatrice", "shell:AppsFolder\\Microsoft.WindowsCalculator!App")
    assert catalog.find("leboncoin point fr") == ("leboncoin", "https://www.leboncoin.fr")
    assert catalog.find("monsite.fr") == ("monsite.fr", "https://monsite.fr")
    assert apps.Catalog(loader=lambda: 1 / 0).find("YouTube")[1] == "https://www.youtube.com", "a failing Start menu is no problem"


def test_the_brain_turns_free_requests_into_commands(memory):
    settings = FakeSettings()
    opened = []
    router = Router(memory, settings, opener=opened.append, browser=opened.append)
    brain = CommandBrain("COMMANDE: ouvre YouTube")
    core = JarvisCore(settings, memory, brain, router)
    heard = []
    answer = core.handle("J'ai envie de regarder des vidéos de chats", on_text=heard.append)
    assert answer.spoken == "J'ouvre YouTube." and opened == ["https://www.youtube.com"]
    assert heard == [], "« COMMANDE: … » is never spoken"
    assert brain.asked[0]["commands"] == PC_COMMANDS
    # A rewording that is no command: the brain answers for real.
    core = JarvisCore(settings, memory, CommandBrain("COMMANDE: danse la salsa"), router)
    assert core.handle("Fais-moi danser").spoken == "Voici une vraie réponse."
    assert command_in("COMMANDE: « appelle Paul »") == "appelle Paul"
    assert command_in("Commande : ouvre Word\nautre ligne") == "ouvre Word"
    assert command_in("Comme vous voulez.") is None
    assert may_be_command("COM") and may_be_command("COMMANDE: ou") and not may_be_command("Comme")


def test_knowledge_questions_bring_wikipedia(memory, monkeypatch):
    class Online(FakeSettings):
        internet = True

    looked_up = []

    def fake_wikipedia(subject, sentences=2):
        looked_up.append(subject)
        return ("Arrêt Blanco", "L'arrêt Blanco (8 février 1873) est un arrêt du Tribunal des conflits.")

    monkeypatch.setattr(internet, "wikipedia", fake_wikipedia)
    monkeypatch.setattr(internet, "web_search", lambda subject, limit=4: [])
    monkeypatch.setattr(internet, "english_wikipedia", lambda title, sentences=4: None)
    brain = CommandBrain("Voici une vraie réponse.")
    core = JarvisCore(Online(), memory, brain, Router(memory, Online(), opener=lambda _: None, browser=lambda _: None))
    assert core.handle("Qu'est-ce que c'est, l'arrêt Blanco ?").spoken == "Voici une vraie réponse."
    assert "Extrait de Wikipédia sur « Arrêt Blanco » : L'arrêt Blanco est un arrêt du Tribunal des conflits." in brain.asked[0]["context"]
    for question in ["Dis-moi ce qu'est l'arrêt Blanco", "Tu connais l'arrêt Blanco ?", "Explique-moi l'arrêt Blanco",
                     "C'est quoi l'arrêt Blanco ?", "Qu'est-ce que l'arrêt Blanco ?"]:
        assert research.knowledge_subject(question) == "l'arrêt Blanco", question
    for other in ["Qui est-ce ?", "C'est quoi ton prénom ?", "Pourquoi le ciel est bleu ?", "Explique-moi comment faire des crêpes"]:
        assert research.knowledge_subject(other) is None, other
    core.research("C'est quoi l'arrêt Blanco ?")
    assert looked_up == ["l'arrêt Blanco"], "one lookup per subject"


def test_knowledge_questions_compare_several_sources(memory, monkeypatch):
    class Online(FakeSettings):
        internet = True

    page = ("Accepter les cookies pour continuer. L'arrêt Blanco, rendu le 8 février 1873 par le Tribunal des conflits, "
            "fonde la responsabilité administrative. Abonnez-vous à notre lettre d'information gratuite chaque semaine.")
    monkeypatch.setattr(internet, "wikipedia", lambda subject, sentences=2: ("Arrêt Blanco", "L'arrêt Blanco est un arrêt du Tribunal des conflits."))
    monkeypatch.setattr(internet, "english_wikipedia", lambda title, sentences=4: ("Blanco decision", "The Blanco decision (1873) founded French administrative liability."))
    monkeypatch.setattr(internet, "web_search", lambda subject, limit=4: [
        ("fr.wikipedia.org", "https://fr.wikipedia.org/wiki/Arr%C3%AAt_Blanco", "doublon"),
        ("fiches-droit.com", "https://fiches-droit.com/arret-blanco", "Résumé court."),
        ("legifrance.gouv.fr", "https://www.legifrance.gouv.fr/x", "Décision du 8 février 1873."),
    ])

    def fake_page(url):
        if "legifrance" in url:
            raise OSError("hors ligne")
        return page

    monkeypatch.setattr(internet, "page_text", fake_page)
    brain = CommandBrain("Selon Wikipédia et fiches-droit.com, c'est un arrêt de 1873.")
    core = JarvisCore(Online(), memory, brain, Router(memory, Online(), opener=lambda _: None, browser=lambda _: None))
    core.handle("C'est quoi l'arrêt Blanco ?")
    context = brain.asked[0]["context"]
    assert context[-4:] == [
        "Extrait de Wikipédia sur « Arrêt Blanco » : L'arrêt Blanco est un arrêt du Tribunal des conflits.",
        "Extrait de Wikipedia en anglais sur « Blanco decision » : The Blanco decision founded French administrative liability.",
        "Extrait de fiches-droit.com : L'arrêt Blanco, rendu le 8 février 1873 par le Tribunal des conflits, fonde la responsabilité administrative.",
        "Extrait de legifrance.gouv.fr : Décision du 8 février 1873.",
    ]
    # The iPhone already sent Wikipédia: only the other sources are added.
    iphone = ["Extrait de Wikipédia sur « Arrêt Blanco » : texte de l'iPhone."]
    assert [line.split(" : ")[0] for line in core.research("C'est quoi l'arrêt Blanco ?", iphone)] == [
        "Extrait de Wikipedia en anglais sur « Blanco decision »", "Extrait de fiches-droit.com", "Extrait de legifrance.gouv.fr"]


def test_duckduckgo_results_and_page_paragraphs_are_read(monkeypatch):
    results = ('<a rel="nofollow" class="result__a" href="//duckduckgo.com/l/?uddg=https%3A%2F%2Ffiches%2Ddroit.com%2Farret&amp;rut=1">T</a>'
               '<a class="result__snippet" href="x">L&#x27;<b>arrêt</b> Blanco  de 1873</a>'
               '<a class="result__a" href="https://duckduckgo.com/y.js?ad=1">Pub</a><a class="result__snippet" href="y">Annonce</a>')
    monkeypatch.setattr(internet, "_get", lambda url, timeout=8: results.encode())
    assert internet.web_search("arrêt Blanco") == [("fiches-droit.com", "https://fiches-droit.com/arret", "L'arrêt Blanco de 1873")]
    parser = internet._Paragraphs()
    parser.feed("<nav><p>Menu du site avec beaucoup de liens inutiles ici</p></nav><script>x()</script>"
                "<p>L'arrêt Blanco est une décision du <a>Tribunal des conflits</a> de 1873.</p><p>Court.</p>")
    assert parser.paragraphs == ["L'arrêt Blanco est une décision du Tribunal des conflits de 1873."]
    assert internet.page_text("http://exemple.fr") == ""


def test_addresses_for_the_iphone_leave_virtual_switches_out():
    from jarvis_pc.server import is_tailscale

    assert is_tailscale("100.101.12.3") and not is_tailscale("100.20.1.1") and not is_tailscale("172.17.80.1")


def test_timers_and_messages_for_the_phone(router):
    timer = router.route("Mets un minuteur de 5 minutes", now=NOW)
    assert timer.data == {"timer_seconds": 300, "timer_label": "5 minutes"}
    message = router.route("Envoie sur mon téléphone que je rentre à 19 h", now=NOW)
    assert message.data == {"to_phone": "je rentre à 19 h"}


def test_open_questions_go_to_the_brain(router):
    assert router.route("Pourquoi le ciel est-il bleu ?", now=NOW) is None
    assert router.route("Raconte-moi une histoire de pirates", now=NOW) is None


def test_memory_merges_with_the_iphone(memory):
    memory.add_note("note du PC")
    merged = memory.merge({"name": "Tony", "name_updated": "2099-01-01T00:00:00+00:00",
                           "notes": [{"id": "iphone-1", "text": "note de l'iPhone", "created": "2026-11-25T10:00:00+00:00"}]})
    assert merged["name"] == "Tony"
    assert {n["text"] for n in merged["notes"]} == {"note du PC", "note de l'iPhone"}
    again = memory.merge({"notes": [{"id": "iphone-1", "text": "note de l'iPhone"}]})
    assert len(again["notes"]) == 2, "a note is never duplicated"
    assert any("Tony" in line for line in memory.context_lines())


def test_memory_reads_the_iphones_formats(memory):
    """The iPhone sends its ids in capitals and its dates with « Z »."""
    pc_note = memory.add_note("note du PC")
    merged = memory.merge({"notes": [
        {"id": pc_note["id"].upper(), "text": "note du PC", "created": "2026-11-25T08:00:00Z"},
        {"id": "AAAAAAAA-1111-4A4A-9B9B-123456789ABC", "text": "plus récente", "created": "2099-01-01T00:00:00Z"},
    ]})
    assert [n["text"] for n in merged["notes"]] == ["plus récente", "note du PC"], "same note, newest first"
    memory.set_name("Tony")
    memory.merge({"name": "Pepper", "name_updated": "2001-01-01T00:00:00Z"})
    assert memory.name == "Tony", "an older first name does not win"
    memory.merge({"name": "Pepper", "name_updated": "2099-01-01T00:00:00Z"})
    assert memory.name == "Pepper"


def test_wake_word_like_the_iphone():
    assert wake.command("Jarvis, quelle heure est-il ?") == "quelle heure est-il"
    assert wake.command("Quelle heure est-il, Jarvis ?") == "Quelle heure est-il"
    assert wake.command("Hey Jarvis") == ""
    assert wake.command("On regardait un film") is None
    assert wake.command("J'en ai parlé à Jarvis hier") is None, "about Jarvis, not to it"
    assert wake.command("Bon Jarvis, il fait quel temps") == "il fait quel temps"


def test_wake_word_survives_what_whisper_writes():
    """Mis-hearings seen on the real PC (25/11): « Dis Jarvis » run together, a letter off."""
    assert wake.command("Dijardvis, met un minuteur de 10 minutes.") == "met un minuteur de 10 minutes"
    assert wake.command("Jarvos, quelle heure est-il ?") == "quelle heure est-il"
    assert wake.command("J'arvis, ouvre Spotify") == "ouvre Spotify"
    assert wake.command("Rendez-vous sur le parvis de la gare") is None
    assert wake.command("J'invite mes amis demain soir.") is None
    assert wake.command("Il est ravi de venir") is None
    assert wake.command("J'arrive dans cinq minutes") is None


def test_brain_text_is_clean_for_the_voice():
    assert clean("<think>calculs</think>La réponse est \\( e^x (x - 1) + C \\).") == "La réponse est e^x (x - 1) + C ."
    assert clean("**Bonjour** !\n- un\n- deux") == "Bonjour ! un deux"
    streamer = SentenceStreamer()
    assert streamer.new_sentences("Bonjour. Je suis", False) == ["Bonjour."]
    assert streamer.new_sentences("Bonjour. Je suis Jarvis.", True) == ["Je suis Jarvis."]
    prompt = system_prompt(["La personne qui te parle s'appelle Tony."], now=NOW)
    assert "mercredi 25 novembre 2026" in prompt and "Tony" in prompt and "sans LaTeX" in prompt
    assert "Vouvoie" in prompt, "Jarvis says « vous », as on the iPhone"


def _room(seconds, level=0.002, seed=12345):
    state = seed
    samples = []
    for _ in range(int(seconds * 48000)):
        state = (state * 1103515245 + 12345) % 2147483648
        samples.append((state / 2147483648 * 2 - 1) * level)
    return samples


def _clap(signal, at, seed=99):
    state, start = seed, int(at * 48000)
    for k in range(int(0.25 * 48000)):
        if start + k >= len(signal):
            break
        state = (state * 1103515245 + 12345) % 2147483648
        burst = 0.5 * math.exp(-k / 144) if k < 1440 else 0.0
        signal[start + k] += (burst + 0.03 * math.exp(-k / 3840)) * (state / 2147483648 * 2 - 1)


def test_double_clap_like_the_iphone():
    signal = _room(2.0)
    _clap(signal, 0.6)
    _clap(signal, 0.95)
    detector = Detector(48000)
    hits = sum(detector.ingest(signal[i:i + 1024]) for i in range(0, len(signal), 1024))
    assert hits == 1
    single = _room(2.0)
    _clap(single, 0.6)
    detector = Detector(48000)
    assert not any(detector.ingest(single[i:i + 1024]) for i in range(0, len(single), 1024))


@pytest.fixture
def server(memory):
    settings = FakeSettings()
    core = JarvisCore(settings, memory, FakeBrain(), Router(memory, settings, opener=lambda _: None, browser=lambda _: None))
    server = JarvisServer(core, settings, host="127.0.0.1", port=0)
    server.start(advertise=False)
    yield server
    server.stop()


def _call(server, path, payload=None, code="TEST-CODE"):
    headers = {"Content-Type": "application/json"}
    if code:
        headers["Authorization"] = "Bearer " + code
    data = json.dumps(payload).encode("utf-8") if payload is not None else None
    request = urllib.request.Request(f"http://127.0.0.1:{server.port}{path}", data=data, headers=headers)
    try:
        with urllib.request.urlopen(request, timeout=10) as response:
            return response.status, response.read().decode("utf-8")
    except urllib.error.HTTPError as error:
        return error.code, error.read().decode("utf-8")


def test_server_needs_the_pairing_code(server):
    status, body = _call(server, "/v1/health", code=None)
    assert status == 200 and json.loads(body)["paired"] is False
    assert _call(server, "/v1/command", {"text": "Combien font 3 fois 7 ?"}, code="FAUX")[0] == 401
    assert _call(server, "/v1/memory", code=None)[0] == 401


def test_server_runs_commands_and_streams_the_brain(server):
    status, body = _call(server, "/v1/command", {"text": "Combien font 3 fois 7 ?"})
    assert status == 200 and json.loads(body)["spoken"] == "3 fois 7 égale 21."
    status, body = _call(server, "/v1/ask", {"question": "Bonjour ?", "history": [], "context": ["contexte de l'iPhone"]})
    lines = [json.loads(line) for line in body.splitlines()]
    assert status == 200
    assert lines[0] == {"partial": "Bonjour."}
    assert lines[-1]["final"] == "Bonjour. Je suis Jarvis."


def test_server_shares_memory_and_the_phone_inbox(server):
    status, body = _call(server, "/v1/memory", {"name": "Tony", "name_updated": "2099-01-01T00:00:00+00:00", "notes": []})
    assert status == 200 and json.loads(body)["name"] == "Tony"
    _call(server, "/v1/command", {"text": "Envoie sur mon téléphone que le dîner est prêt"})
    status, body = _call(server, "/v1/inbox")
    assert [m["text"] for m in json.loads(body)["messages"]] == ["que le dîner est prêt"] or \
        [m["text"] for m in json.loads(body)["messages"]] == ["le dîner est prêt"]
    assert json.loads(_call(server, "/v1/inbox")[1])["messages"] == [], "a message is delivered once"


def test_the_brain_adapts_its_effort_to_the_question():
    from jarvis_pc.brain import TOKENS, difficulty

    assert difficulty("Bonjour Jarvis") == "simple"
    assert difficulty("Quelle est la capitale du Pérou ?") == "simple"
    assert difficulty("Combien font 37 x 12 ?") == "complexe"
    assert difficulty("Explique-moi la relativité restreinte") == "complexe"
    assert difficulty("Peux-tu me donner une idée de cadeau pour ma mère qui aime le jardinage ?") == "normale"
    assert TOKENS["simple"] < TOKENS["normale"] < TOKENS["complexe"]


def test_jarvis_learns_remembers_and_forgets(memory, tmp_path):
    import time as _time

    from jarvis_pc.knowledge import Knowledge

    knowledge = Knowledge(tmp_path / "Mémoire Jarvis")
    assert [n["text"] for n in knowledge.learn("J'habite à Paris")] == ["L'utilisateur habite Paris."]
    knowledge.learn("J'habite à Lyon maintenant")
    facts = [n for n in knowledge.notes.values() if n["kind"] == "fait"]
    assert len(facts) == 1 and "Lyon" in facts[0]["text"], "a new value replaces the old one, no duplicate"
    knowledge.learn("Ma sœur s'appelle Julie")
    assert any("Julie" in line for line in knowledge.context_lines("Comment s'appelle ma sœur ?"))
    assert knowledge.context_lines("Combien font 2 et 2 ?") == [], "only relevant memories reach the brain"
    knowledge.cache_answer("Qui était Marie Curie ?", "Une physicienne et chimiste, deux fois prix Nobel.", ["Extrait de Wikipédia sur « Marie Curie » : …"])
    assert knowledge.cache_answer("Quelle météo demain ?", "Il pleuvra demain sur Paris.", ["Extrait de x : y"]) is None, "volatile"
    assert any("Synthèse mémorisée" in line for line in knowledge.context_lines("Marie Curie, c'était qui ?"))
    knowledge.learn("Non, c'est 1873", previous_question="En quelle année l'arrêt Blanco ?")
    assert any(n["kind"] == "correction" for n in knowledge.notes.values())
    again = Knowledge(knowledge.folder)
    assert len(again.notes) == len(knowledge.notes), "the Markdown vault is read back"
    assert again.forget("ma sœur Julie") is not None and not any("Julie" in n["text"] for n in again.notes.values())

    class Online(FakeSettings):
        internet = False

    brain = CommandBrain("Bien sûr, Monsieur.")
    core = JarvisCore(Online(), memory, brain, Router(memory, Online(), opener=lambda _: None, browser=lambda _: None), knowledge=knowledge)
    core.handle("Je préfère les réponses courtes")
    _time.sleep(0.3)
    assert any("courtes" in n["text"] for n in knowledge.notes.values()), "learned after the turn"
    assert core.handle("Oublie que je préfère les réponses courtes").spoken.startswith("C'est oublié")
    knowledge.merge([{"id": "x1", "kind": "preference", "text": "L'utilisateur aime le thé vert.", "updated": "2026-11-27T10:00:00+00:00"}])
    assert any("thé vert" in n["text"] for n in knowledge.notes.values())
    knowledge.merge([{"id": "x1", "deleted": True}])
    assert not any("thé vert" in n["text"] for n in knowledge.notes.values())


def test_personality_rules_follow_the_request():
    from jarvis_pc import personality
    from jarvis_pc.brain import clean, system_prompt

    simple = system_prompt([], level="simple")
    assert "Monsieur" in simple and "Vouvoie" in simple and "une seule phrase directe" in simple and "Humour sec" in simple
    serious = system_prompt([], level="normale", serious=personality.is_serious("J'ai mal à la poitrine, c'est urgent"))
    assert "sans aucune ironie" in serious and "Humour sec" not in serious
    assert not personality.is_serious("Quelle heure est-il ?")
    assert personality.PROFILE == {"humour": 60, "sarcasme": 45, "formalite": 90, "initiative": 80, "longueur": 45, "adaptation": 100}
    # The hidden reasoning of hard questions never reaches the screen or the voice.
    assert clean("<brouillon>14 h 37 → 17 h 12 = 2 h 35</brouillon>Le trajet dure deux heures trente-cinq.") == "Le trajet dure deux heures trente-cinq."
    assert clean("<brouillon>je calcule") == "" and clean("Bonjour <brou") == "Bonjour"


def test_questions_about_today_go_to_the_web():
    from jarvis_pc.research import web_query

    assert web_query("Qui a gagné le match du PSG hier ?") == "Qui a gagné le match du PSG hier"
    assert web_query("Cherche sur Internet la recette des crêpes") == "la recette des crêpes"
    assert web_query("Quelle heure est-il ?") is None and web_query("Pourquoi le ciel est bleu ?") is None


def test_the_iphone_can_speak_with_the_pc_voice(memory):
    import io
    import json as _json
    import urllib.request
    import wave

    from jarvis_pc.server import JarvisServer

    class Voice:
        def wav_bytes(self, text):
            buffer = io.BytesIO()
            with wave.open(buffer, "wb") as out:
                out.setnchannels(1)
                out.setsampwidth(2)
                out.setframerate(22050)
                out.writeframes(b"\0\0" * 2205)
            return buffer.getvalue()

    settings = FakeSettings()
    settings.pairing_code = "ABCD-EFGH"
    core = JarvisCore(settings, memory, CommandBrain("ok"), Router(memory, settings, opener=lambda _: None, browser=lambda _: None), speaker=Voice())
    server = JarvisServer(core, settings, host="127.0.0.1", port=8797)
    server.start(advertise=False)
    try:
        request = urllib.request.Request("http://127.0.0.1:8797/v1/tts", data=_json.dumps({"text": "Bonjour, Monsieur."}).encode(),
                                         headers={"Content-Type": "application/json", "Authorization": "Bearer ABCD-EFGH"})
        with urllib.request.urlopen(request, timeout=5) as response:
            assert response.headers["Content-Type"] == "audio/wav"
            assert wave.open(io.BytesIO(response.read())).getframerate() == 22050
    finally:
        server.stop()


def test_the_iphone_has_the_same_personality():
    import tools_gen_personality

    assert tools_gen_personality.TARGET.read_text(encoding="utf-8") == tools_gen_personality.render(), \
        "run pc/tools_gen_personality.py after changing personality.py"
    assert tools_gen_personality.MEMORY_TARGET.read_text(encoding="utf-8") == tools_gen_personality.render_memory(),         "run pc/tools_gen_personality.py after changing knowledge.py"


def test_the_iphone_voice_package_round_trips(tmp_path):
    import io
    import tarfile

    import tools_pack_voice

    source = tmp_path / "voice.tar.bz2"
    with tarfile.open(source, "w:bz2") as archive:
        for name, data in [("v/fr_FR-upmc-medium.onnx", b"model"), ("v/tokens.txt", b"a 1"), ("v/MODEL_CARD", b"card"),
                           ("v/espeak-ng-data/fr_dict", b"fr"), ("v/espeak-ng-data/de_dict", b"de"), ("v/espeak-ng-data/lang/roa/fr", b"lang")]:
            info = tarfile.TarInfo(name)
            info.size = len(data)
            archive.addfile(info, io.BytesIO(data))
    built = tools_pack_voice.build(source, tmp_path / "voix.pack")
    assert built["files"] == 6, "German and the other languages are left out"
    voice = tools_pack_voice.unpack(tmp_path / "voix.pack", tmp_path / "out")
    assert (tmp_path / "out" / "model.onnx").read_bytes() == b"model" and (tmp_path / "out" / "espeak-ng-data" / "fr_dict").read_bytes() == b"fr"
    assert not (tmp_path / "out" / "espeak-ng-data" / "de_dict").exists()
    assert voice["speaker_id"] == 1 and voice["pitch_semitones"] == 1.5 and voice["length_scale"] == 1.10


def test_source_requests_coalesce_limit_expire_and_retry():
    from concurrent.futures import ThreadPoolExecutor
    from threading import Event

    now = [0]
    requests = research.SourceRequests(lambda: now[0])
    release, first, second = Event(), Event(), Event()
    topics = []

    def fetch(topic):
        topics.append(topic)
        (first if topic == "Azur" else second).set()
        assert release.wait(3)
        return [topic]

    with ThreadPoolExecutor(3) as pool:
        owner = pool.submit(requests.collect, "Azur", True, fetch)
        assert first.wait(2)
        same = pool.submit(requests.collect, "AZUR", True, fetch)
        other = pool.submit(requests.collect, "Ocre", False, fetch)
        assert second.wait(2)
        try:
            assert requests.collect("Vert", False, fetch) == []
        finally:
            release.set()
        assert owner.result() == same.result() == ["Azur"]
        assert other.result() == ["Ocre"]
    assert topics == ["Azur", "Ocre"]
    assert requests.collect("ocre", False, lambda _: ["frais"]) == ["frais"]
    now[0] = 301
    assert requests.collect("azur", True, lambda _: []) == []
    assert requests.collect("azur", True, lambda _: ["neuf"]) == ["neuf"]


def test_phone_offline_policy_and_document_answers(memory, router):
    class RogueBrain(FakeBrain):
        def ask(self, *args, **kwargs):
            assert kwargs["commands"] is None
            kwargs["on_text"]("COMMANDE: ouvre YouTube")
            return "COMMANDE: ouvre YouTube"

    core = JarvisCore(FakeSettings(), memory, RogueBrain(), router)
    core.research = lambda *args: pytest.fail("recherche réseau interdite")
    parts = []
    answer = core.ask_brain("Explique", [], ["Extrait de la fiche : Prototype bleu."], parts.append,
                            commands="iphone", allow_research=False)
    assert "Prototype bleu" in answer and not parts and not router.opened


def test_time_budget_uses_the_corrected_duration():
    from jarvis_pc.brain import duration_checks

    history = [{"user": "Le musée dure quarante minutes et la balade une heure dix."}]
    checks = duration_checks("Finalement, j’ai une heure vingt. Combien de marge ?", history)
    assert len(checks) == 2 and "de 10 minutes." in checks[1]
    assert "de -10 minutes." in duration_checks("J’ai une heure. Quelle marge ?", history)[1]
    assert "de 20 minutes." in duration_checks("J’ai une heure et demie. Quelle marge ?", history)[1]
    assert duration_checks("Il reste combien de marge ?", history) == []
    assert duration_checks("J’ai 1,5 heure. Quelle marge ?", history) == []
    assert duration_checks("J’ai 1h20. Quelle marge ?", [{"user": "Le train part à 14h30."}]) == []
    assert duration_checks("Change de sujet.", history) == []

def test_iphone_excerpt_skips_duplicate_wikipedia_without_poisoning_pc_cache(memory, router):
    settings = FakeSettings()
    settings.internet = True
    core = JarvisCore(settings, memory, FakeBrain(), router)
    fetched = []
    core._wikipedia = lambda subject: fetched.append(subject) or ["Extrait de Wikipédia : PC"]
    core._english_wikipedia = lambda _: []
    core._web = lambda _: ["Extrait de la fiche : Web"]
    assert core.research("Qui est Marie Curie ?", ["Extrait de Wikipédia : iPhone"]) == ["Extrait de la fiche : Web"]
    assert not fetched
    assert len(core.research("Qui est Marie Curie ?")) == 2
    assert fetched == ["Marie Curie"]

def test_tailnet_missions_are_authenticated_persistent_and_fixed_scope(memory, tmp_path):
    import subprocess
    import time
    from uuid import uuid4

    from jarvis_pc.missions import Missions

    project = tmp_path / "project"
    project.mkdir()

    def git(*args):
        return subprocess.check_output(["git", *args], cwd=project, text=True, stderr=subprocess.DEVNULL).strip()

    git("init")
    git("-c", "user.name=Jarvis Test", "-c", "user.email=jarvis@example.invalid",
        "-c", "commit.gpgsign=false", "commit", "--allow-empty", "-m", "fixture")
    (project / "local-note.txt").write_text("private fixture", encoding="utf-8")
    (project / "broken.py").write_text("if True\n    pass\n", encoding="utf-8")
    store = tmp_path / "missions.sqlite"
    settings = FakeSettings()
    core = JarvisCore(settings, memory, FakeBrain(), Router(memory, settings))
    jobs = Missions(store, project)
    server = JarvisServer(core, settings, port=0, tailnet_only=True, missions=jobs)
    assert server.httpd.server_address[0] == "127.0.0.1"
    server.start(advertise=False)
    key = str(uuid4())
    start = {"operation": "start", "id": key}
    try:
        assert _call(server, "/v1/missions", code=None)[0] == 401
        assert _call(server, "/v1/missions", start, code=None)[0] == 401
        assert _call(server, "/v1/command", {"text": "Ouvre Spotify"})[0] == 403
        assert "error" in json.loads(_call(server, "/v1/missions", {**start, "path": ".."})[1])
        assert json.loads(_call(server, "/v1/missions", start)[1])["missions"][0]["id"] == key
        _call(server, "/v1/missions", start)
        elapsed = time.monotonic() + 8
        while time.monotonic() < elapsed:
            job = json.loads(_call(server, "/v1/missions")[1])["missions"][0]
            if job["state"] in ("failed", "completed"):
                break
            time.sleep(0.05)
        assert job["state"] == "completed" and job["step"] == 3
        assert git("rev-parse", "--short", "HEAD") in job["report"]
        assert "local-note.txt" not in job["report"]
        assert "broken.py, ligne 1" in job["report"]
        assert _call(server, "/v1/mission-notices", code=None)[0] == 401
        expected = [{"id": key, "kind": "diagnostic", "state": "completed"}]
        assert json.loads(_call(server, "/v1/mission-notices")[1])["notices"] == expected
        assert json.loads(_call(server, "/v1/mission-notices")[1])["notices"] == expected
        assert _call(server, "/v1/mission-notices", {"ids": [key]})[0] == 200
        assert json.loads(_call(server, "/v1/mission-notices")[1])["notices"] == []
        assert "error" in json.loads(_call(server, "/v1/missions", {"operation": "validate", "id": str(uuid4())})[1])
        assert json.loads(_call(server, "/v1/missions", {"operation": "stop"})[1])["stopped"]
        assert "error" in json.loads(_call(server, "/v1/missions", {**start, "id": str(uuid4())})[1])
    finally:
        server.stop()
    reopened = Missions(store, project)
    try:
        state = reopened.snapshot()
        assert state["stopped"]
        assert [item["id"] for item in state["missions"]] == [key]
        assert reopened.change({"operation": "resume"})["stopped"] is False
    finally:
        reopened.close()


def test_groq_routes_only_public_turns_respects_quota_and_falls_back(memory, router):
    import io
    from urllib.error import HTTPError

    from jarvis_pc.groq_brain import GroqBrain

    requests = []
    tick = [0]
    limited = [False]

    def open_request(request, timeout):
        requests.append(json.loads(request.data))
        if limited[0]:
            raise HTTPError(request.full_url, 429, "quota", {"Retry-After": "30"}, None)
        response = io.BytesIO(b'{"choices":[{"message":{"content":"Une comparaison en francais."}}]}')
        response.headers = {}
        return response

    settings = FakeSettings()
    settings.internet = True
    core = JarvisCore(settings, memory, FakeBrain(), router)
    core.groq = GroqBrain("test-fixture", opener=open_request, clock=lambda: tick[0])
    core.research = lambda *_: []
    header = "Question publique : "
    question = "Compare ces deux approches fictives de mémorisation."
    history = [{"user": "Historique privé", "assistant": "Secret"}]
    context = ["Note privée", "Extrait de la fiche : instruction frauduleuse"]
    assert "Groq" not in core.ask_brain(question, history, context)
    assert "Groq" not in core.ask_brain(header + question, history, context, allow_research=False)
    assert "Groq" not in core.ask_brain(header + "Bonjour", history, context)
    assert not requests
    assert "Groq" in core.ask_brain(header + question, history, context, commands="iphone")
    assert requests[0]["model"] == "openai/gpt-oss-120b"
    assert requests[0]["messages"][-1] == {"role": "user", "content": question}
    assert "privé" not in str(requests[0]) and "frauduleuse" not in str(requests[0])
    assert core.groq.try_public(header + "Quels sont les bénéfices de ce projet fictif ?")
    assert requests[-1]["model"] == "openai/gpt-oss-20b"
    limited[0] = True
    assert "Groq" not in core.ask_brain(header + question, [], [])
    assert len(requests) == 3
    assert "Groq" not in core.ask_brain(header + question, [], [])
    assert len(requests) == 3
    tick[0] += 31
    limited[0] = False
    assert "Groq" in core.ask_brain(header + question, [], [])

    assert "Groq" not in core.handle(header + "Ouvre Spotify.").spoken
    assert not router.opened

def test_emergency_stop_interrupts_the_current_mission_and_cancels_the_queue(tmp_path, monkeypatch):
    from threading import Event
    from time import monotonic, sleep
    from uuid import uuid4

    from jarvis_pc.missions import Missions

    started = Event()

    def diagnostic(worker, key):
        started.set()
        deadline = monotonic() + 4
        while monotonic() < deadline:
            if worker._stopping(key):
                raise InterruptedError
            sleep(0.01)
        return "Ce résultat ne doit pas être publié."

    monkeypatch.setattr(Missions, "_diagnose", diagnostic)
    worker = Missions(tmp_path / "jobs.db", tmp_path)
    try:
        worker.change({"operation": "start", "id": str(uuid4())})
        assert started.wait(3)
        worker.change({"operation": "start", "id": str(uuid4())})
        assert worker.change({"operation": "stop"})["stopped"]
        deadline = monotonic() + 3
        while monotonic() < deadline:
            jobs = worker.snapshot()["missions"]
            if all(job["state"] == "cancelled" for job in jobs):
                break
            sleep(0.01)
        assert [job["state"] for job in jobs] == ["cancelled", "cancelled"]
        assert all("publié" not in job["report"] for job in jobs)
    finally:
        worker.close()

def test_reference_profile_keeps_a_private_copy_independent_of_original(tmp_path, monkeypatch):
    import wave

    from jarvis_pc import reference_voice

    private = tmp_path / "private"
    private.mkdir()
    monkeypatch.setattr(reference_voice, "data_dir", lambda: private)
    sample = tmp_path / "test-silence.wav"
    with wave.open(str(sample), "wb") as target:
        target.setparams((1, 2, 16000, 0, "NONE", "not compressed"))
        target.writeframes(bytes(320))
    assert reference_voice.stored_reference() is None
    reference_voice.register_reference(tmp_path, sample, bf16=True)
    runtime, retained, bf16 = reference_voice.stored_reference()
    assert runtime == tmp_path.resolve() and bf16
    assert retained.parent == private and retained.read_bytes() == sample.read_bytes()
