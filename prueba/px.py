import asyncio,pproxy
l=asyncio.new_event_loop();asyncio.set_event_loop(l)
for u in ["http://127.0.0.1:7001","http://127.0.0.1:7002#u:p@ss","socks5://127.0.0.1:7003","socks5://127.0.0.1:7004#u:p@ss"]:
    l.run_until_complete(pproxy.Server(u).start_server({'rserver':[],'authtime':-1,'verbose':lambda s,u=u:print(u,s,flush=True)}))
l.run_forever()
