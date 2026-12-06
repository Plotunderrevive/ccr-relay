#!/usr/bin/env python3
"""Generate a random tunnel name from 3 English words."""
import random, sys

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

def gen():
    return "-".join(random.sample(WORDS, 3))

if __name__ == "__main__":
    print(gen())
