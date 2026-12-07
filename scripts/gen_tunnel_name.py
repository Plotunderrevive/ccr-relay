#!/usr/bin/env python3
"""Generate a tunnel name from 3 English words.

With an argument (the session hash), the name is derived from it deterministically: the same chat gets the same
tunnel name on every wake, so the tunnel address stays stable and old names do not pile up on the server.
Without an argument the name is random (old behaviour)."""
import hashlib, random, sys

WORDS = [
    "alpha","blade","calm","dart","echo","flame","glow","haze","iron","jade",
    "keen","lark","mist","nova","opal","peak","quill","reef","sage","tide",
    "ultra","vale","wave","xenon","yarn","zeal","amber","birch","cliff","dawn",
    "elm","frost","grain","hawk","ivy","jewel","knot","lake","moon","nest",
    "oak","pine","quartz","rain","snow","thorn","umbra","vine","wren","zinc",
    "arch","bolt","cove","dune","edge","fern","glen","hull","isle","jet",
    "kite","lime","marsh","node","ore","plum","quad","ridge","stem","trail",
    "unit","volt","whirl","axis","yew","zone","anvil","brook","coral","drift",
    "etch","flint","gust","helm","ink","jolt","kelp","lotus","maple","nimble",
    "orbit","prism","raven","slate","torch","umber","vortex","willow","oxide","spark",
]

def gen(seed=None):
    rnd = random.Random(hashlib.sha256(seed.encode()).digest()) if seed else random
    return "-".join(rnd.sample(WORDS, 3))

if __name__ == "__main__":
    print(gen(sys.argv[1].strip() if len(sys.argv) > 1 and sys.argv[1].strip() else None))
