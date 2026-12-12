import colour,numpy as np,json,pathlib,shutil
out=pathlib.Path(__file__).resolve().parents[1]/'ColorResources';out.mkdir(exist_ok=True)
profiles=[('slog3cine','Sony S-Log3 / S-Gamut3.Cine','S-Log3','S-Gamut3.Cine'),('slog3','Sony S-Log3 / S-Gamut3','S-Log3','S-Gamut3'),('slog2','Sony S-Log2 / S-Gamut','S-Log2','S-Gamut'),('logc3','ARRI LogC3 EI800 / AWG3','ARRI LogC3','ARRI Wide Gamut 3'),('logc4','ARRI LogC4 / AWG4','ARRI LogC4','ARRI Wide Gamut 4'),('clog2','Canon Log2 / Cinema Gamut','Canon Log 2','Cinema Gamut'),('clog3','Canon Log3 / Cinema Gamut','Canon Log 3','Cinema Gamut'),('vlog','Panasonic V-Log / V-Gamut','V-Log','V-Gamut'),('flog','Fujifilm F-Log / F-Gamut','F-Log','F-Gamut'),('flog2','Fujifilm F-Log2 / F-Gamut','F-Log2','F-Gamut'),('nlog','Nikon N-Log / BT.2020','N-Log','ITU-R BT.2020'),('applelog','Apple Log / BT.2020','Apple Log Profile','ITU-R BT.2020'),('dlog','DJI D-Log / D-Gamut','D-Log','DJI D-Gamut'),('redlog','RED Log3G10 / REDWideGamutRGB','Log3G10','REDWideGamutRGB')]
x=np.linspace(-.125,1.125,8192);catalog=[]
for id,name,curve,gamut in profiles+[('pq','HDR PQ / BT.2020','PQ','ITU-R BT.2020'),('hlg','HDR HLG / BT.2020','HLG','ITU-R BT.2020')]:
 if curve=='PQ':y=colour.models.eotf_ST2084(np.clip(x,0,1))/203
 elif curve=='HLG':y=colour.models.oetf_inverse_BT2100_HLG(np.maximum(x,0))
 else:y=colour.log_decoding(x,function=curve)
 y=np.nan_to_num(y,nan=0,posinf=65504,neginf=-65504);y=np.clip(y,-65504,65504)
 rgba=np.stack([y,y,y,np.ones_like(y)],axis=-1).astype('<f4');rgba.tofile(out/(id+'.bin'))
 m=colour.matrix_RGB_to_RGB(colour.RGB_COLOURSPACES[gamut],colour.RGB_COLOURSPACES['sRGB'],chromatic_adaptation_transform='CAT02')
 catalog.append(dict(id=id,name=name,curve=curve,gamut=gamut,matrix=m.flatten().tolist(),count=len(x),minimum=-.125,maximum=1.125))
(out/'catalog.json').write_text(json.dumps(catalog,indent=2))
# Golden test vectors independent of interpolation from source decoder.
gold=[]
for id,name,curve,gamut in profiles:
 vals=np.array([.01,.18,1.,4.])
 enc=colour.log_encoding(vals,function=curve)
 dec=colour.log_decoding(enc,function=curve)
 assert np.max(np.abs(dec-vals))<.001,(id,dec)
 gold.append(dict(id=id,encoded=enc.tolist(),linear=dec.tolist()))
(out/'golden.json').write_text(json.dumps(gold,indent=2))
for p in pathlib.Path(colour.__file__).parents[1].glob('colour_science-*.dist-info/licenses/LICENSE'):
 shutil.copy(p,out/'Colour-BSD-LICENSE.txt')
(out/'NOTICE.txt').write_text('Transfer tables generated with Colour Science 0.4.6 (BSD-3-Clause), https://github.com/colour-science/colour . Each catalog entry records its curve and camera primaries. Matrices use CAT02 to linear sRGB. No camera look LUT is used. 8192 samples, normalized code domain -0.125..1.125. HDR PQ is absolute nits / 203. HLG table is inverse OETF; system OOTF is applied per pixel. Log defaults are reference function normalized code values; UI can recover legal code range explicitly. DJI D-Log is NOT D-Log M. ARRI LogC3 uses EI800. No RAW SDK is included.\n')
print('Baked',len(catalog),'profiles; all log roundtrips passed')
colors=[]
for p in catalog:
 code=np.array([.18,.4,.63]);curve=p['curve']
 if curve=='PQ':val=colour.models.eotf_ST2084(code)/203
 elif curve=='HLG':
  val=colour.models.oetf_inverse_BT2100_HLG(code);val*=np.dot(val,[.2627,.6780,.0593])**.2*1000/203
 else:val=colour.log_decoding(code,function=curve)
 expected=np.array(p['matrix']).reshape(3,3)@val
 colors.append(dict(id=p['id'],encoded=code.tolist(),expected=expected.tolist()))
(out/'golden-colors.json').write_text(json.dumps(colors,indent=2))
