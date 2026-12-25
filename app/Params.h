// X(id, section, label, min, max, default, options, pocket). Options make it a list, "toggle" a switch.
// pocket: 0 built into a core, 1 an estimate, 2 not possible as designed
#define PARAMS \
X(sm_bg,"Smoothing","Far scenery",0,7,0,"Pixels|Core Smooth|hq2x|hq4x|xBR|Flow|Painted|Ink",1) \
X(sm_fr,"Smoothing","Front scenery",0,7,0,"Pixels|Core Smooth|hq2x|hq4x|xBR|Flow|Painted|Ink",1) \
X(sm_sp,"Smoothing","Sprites",0,7,0,"Pixels|Core Smooth|hq2x|hq4x|xBR|Flow|Painted|Ink",1) \
X(keep,"Smoothing","Keep detail",0,1,0.6,"",2) \
X(ded,"Clean-up","Dedither",0,2,0,"Off|Checkerboard|+ Stripes",0) \
X(tv,"Clean-up","TV signal",0,3,0,"Off|S-Video|Composite|Full Blend",0) \
X(shadow,"Light","Sun shadows",0,1,0,"",1) \
X(ao,"Light","Contact shade",0,1,0,"",1) \
X(gi,"Light","Real light",0,1,0,"",2) \
X(rim,"Light","Rim light",0,1,0,"",1) \
X(glow,"Light","Glow",0,2,0,"",1) \
X(shafts,"Light","Light shafts",0,1,0,"",1) \
X(night,"Light","Darkness",0,1,0,"",1) \
X(lantern,"Light","Sprite halo",0,1,0,"",1) \
X(torch,"Light","Torch",0,1.5,0,"",1) \
X(torchr,"Light","Torch size",20,200,70,"",1) \
X(cast,"Light","Torch shadows",0,1,0.8,"",2) \
X(relief,"Light","Relief",0,1,0,"",1) \
X(steps,"Light","Light steps",0,8,0,"",1) \
X(mouse,"Light","Torch follows",0,1,0,"Hero|Mouse",1) \
X(hour,"Time of day","Hour",0,24,12,"",1) \
X(cycle,"Time of day","Run the clock",0,1,0,"toggle",1) \
X(trail,"Motion","Dash trail",0,1,0,"",2) \
X(ltrail,"Motion","Light trails",0,1,0,"",2) \
X(rush,"Motion","Speed blur",0,1,0,"",1) \
X(depth,"Atmosphere","Far blur",0,1,0,"",2) \
X(haze,"Atmosphere","Far haze",0,1,0,"",1) \
X(tilt,"Atmosphere","Tilt-shift",0,1,0,"",2) \
X(fog,"Atmosphere","Living mist",0,1,0,"",2) \
X(motes,"Atmosphere","Dust",0,1,0,"",1) \
X(vign,"Atmosphere","Vignette",0,1,0,"",1) \
X(pop,"Layers","Color pop",0,1,0,"",1) \
X(outline,"Layers","Sprite outline",0,1,0,"",1) \
X(who,"Layers","Rim and outline on",0,1,0,"Everyone|Hero",2) \
X(lens,"Layers","Layer Lens",0,7,0,"Off|Sprites Only|Hide Sprites|Background 1 Only|Background 2 Only|Background 3 Only|Hide Background 1|Split View",0) \
X(area,"Layers","Lens area",0,2,0,"Moving Circle|Right Half|Full Screen",0) \
X(health,"Layers","Low Health Effects",0,1,0,"toggle",0) \
X(scr,"Screen","Screen",0,9,0,"Off|PVM-20L5|PVM-2030|Living Room TV|PC Monitor|Green P1|Long Glow P39|Amber P3|Black and White|Radar P7",1) \
X(lsize,"Screen","Tube size",0,2,0,"True Size|1.5x|2x",1) \
X(stripe,"Screen","Stripes",0,2,0,"Auto|Off|On",1) \
X(cable,"Screen","Cable",0,2,0,"Auto|RGB|Composite",2) \
X(zoom,"Screen","Magnify",1,16,1,"",2) \
X(gain,"Screen","Brightness",0.5,2,1,"",1) \
X(halo,"Screen","Glass halo",0,2,1,"",2) \
X(room,"Screen","Room light",0,1,0,"",2) \
X(peaks,"Screen","HDR highlights",0,1,1,"toggle",2) \
X(strips,"Screen","Display pixels",0,4,0,"Auto|Whole|RGB Stripes|BGR Stripes|QD-OLED",2) \
X(front,"This game","Front scenery",0,4,0,"Auto|None|Background 1|Background 2|Both",0) \
X(hud,"This game","Status display",0,2,0,"Auto|None|Background 3",0) \
X(hudspr,"This game","Plain edge sprites",0,1,0,"toggle",0)
