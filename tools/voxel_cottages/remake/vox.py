import struct,numpy as np
def read_vox(p):
    d=open(p,'rb').read(); assert d[:4]==b'VOX '
    i=8; models=[]; size=None; pal=None
    def chunks(i,end):
        while i<end:
            cid=d[i:i+4]; n,m=struct.unpack('<II',d[i+4:i+12]); yield cid,d[i+12:i+12+n],i+12+n,m; i+=12+n+m
    main=d[8:]
    i=8; cid=d[i:i+4]; n,m=struct.unpack('<II',d[i+4:i+12]); i+=12+n
    for cid,c,ci,m in chunks(i,i+m):
        if cid==b'SIZE': size=struct.unpack('<III',c[:12])
        elif cid==b'XYZI':
            k=struct.unpack('<I',c[:4])[0]; a=np.frombuffer(c[4:4+4*k],dtype=np.uint8).reshape(-1,4); models.append((size,a))
        elif cid==b'RGBA': pal=np.frombuffer(c[:1024],dtype=np.uint8).reshape(256,4)
    return models,pal
if __name__=='__main__':
    import sys
    ms,pal=read_vox(sys.argv[1])
    for s,a in ms: print('model size',s,'voxels',len(a),'colours',len(np.unique(a[:,3])))
    print('palette', pal is not None)
