import json,sys
t=open(sys.argv[1]).read().split("\n",1)[1]; d=json.loads(t)
print("CRASH",d.get("exception"),d.get("termination"),d.get("asi"))
im=d["usedImages"]
for th in d["threads"]:
    if th.get("triggered"):
        for f in th["frames"][:28]: print("CRASH  ",im[f["imageIndex"]].get("name"),f.get("symbol"),f.get("symbolLocation"),f.get("sourceFile"),f.get("sourceLine"))
