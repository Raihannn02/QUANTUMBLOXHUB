-- QUANTUMBLOXHUB — My Anime Mine research trees Z1-Z17 (generated from the live MineConfig, 2026-12-28)
-- Compact on purpose: nodes are "Id:pips:parentIndexes:completionPips". Costs are one base64 digit per pip: the rise
-- since the pip before in log10 steps of 0.01 ("~" + 2 digits = absolute
-- value, "*" + digit = that many pips at the same price). Rounded up, so an estimate is
-- never below the real price and at most 2.4% above it.

local M = {}

M.FAMILY = {
    Deposits = "NodeCount",
    Luck = "Luck",
    Density = "NodeLevel",
    Yield = "OreYield",
    Fracture = "NodeHealth",
    Unearth = "Unearth",
    Prospect = "Prospect",
    Force = "Force",
    Regrowth = "Regrowth",
    Refine = "Refine",
    Overdrive = "Crit",
    Assay = "Assay",
    Windfall = "Windfall",
    Tempo = "Tempo",
    Motherlode = "Lode",
    Awakening = "Awaken",
    Koi = "Koi",
    Kitsune = "Kitsune",
    Clam = "Clam",
    Rootlines = "Rootlines",
    Frostcarve = "Frostcarve",
    Colossus = "BigNode",
}

local RAW_TREES = {
    Z1 = "Deposits1:3 Luck1:3:1 Density1:1:1 Yield1:3:1 Fracture1:3:1 Luck2:3:2 Density2:1:3 Yield2:3:4 Deposits2:4:4 Fracture2:3:5 Unearth1:3:6 Prospect1:3:8.9 Fracture3:2:10",
    Z2 = "Luck1:3 Deposits1:3:1 Density1:2:1 Luck2:3:1 Yield1:3:1 Fracture1:3:1 Deposits2:4:2 Density2:1:3 Luck3:4:4 Yield2:3:5 Fracture2:3:6 Unearth1:3:7.9 Prospect1:3:9.10 Force1:3:11",
    Z3 = "Fracture1:3 Deposits1:3:1 Density1:2:1 Fracture2:3:1 Yield1:2:1 Luck1:3:1 Deposits2:4:2 Density2:1:3 Fracture3:4:4 Yield2:2:5 Luck2:3:6 Regrowth1:3:7 Density3:1:8 Force1:3:9 Yield3:2:10 Unearth1:3:11 Regrowth2:3:12 Force2:3:14 Prospect1:3:15 Refine1:5:16 Force3:2:18.17 Overdrive:4:18.19.20",
    Z4 = "Yield1:2 Luck1:3:1 Density1:2:1 Yield2:2:1 Deposits1:3:1 Fracture1:3:1 Luck2:3:2 Density2:1:3 Yield3:2:4 Deposits2:4:5 Fracture2:3:6 Unearth1:3:7 Density3:1:8 Refine1:2:9 Prospect1:3:9.10 Force1:3:11 Unearth2:3:12 Luck3:2:12 Refine2:2:14 Prospect2:3:15 Regrowth1:3:16 Refine3:1:19.17.20",
    Z5 = "Deposits1:3 Luck1:3:1 Density1:2:1 Yield1:2:1 Deposits2:4:1 Fracture1:3:1 Luck2:3:2 Density2:2:3 Yield2:2:4 Unearth1:3:5.2 Fracture2:3:6 Luck3:4:7 Density3:1:8 Yield3:2:9 Unearth2:3:10 Fracture3:2:11 Refine1:3:15 Force1:3:14.16 Prospect1:3:14 Regrowth1:3:16 Refine2:2:17 Force2:3:18 Prospect2:3:19 Regrowth2:3:20 Overdrive:5:22.23.24",
    Z6 = "Deposits1:3 Luck1:3:1 Density1:2:1 Yield1:2:1 Deposits2:4:1 Fracture1:3:1 Luck2:3:2 Density2:2:3 Yield2:2:4 Unearth1:3:5 Fracture2:3:6 Luck3:4:7 Density3:1:8 Yield3:1:9 Unearth2:3:10 Fracture3:4:11 Refine1:2:12 Force1:3:14.16 Prospect1:3:15 Regrowth1:3:16 Refine2:2:17 Force2:3:18 Prospect2:3:19 Regrowth2:3:20 Refine3:1:21 Force3:2:22 Overdrive:5:25.26 Luck4:3:12 Yield4:1:18 Unearth3:1:23 Prospect3:2:23 Force4:3:26 Overdrive2:3:27",
    Z7 = "Deposits1:3 Luck1:3:1 Density1:2:1 Yield1:2:1 Deposits2:4:1 Fracture1:3:1 Luck2:3:2 Density2:1:3 Yield2:2:4 Unearth1:3:5 Fracture2:3:6 Luck3:4:7 Density3:1:8 Yield3:1:9 Unearth2:3:10 Fracture3:4:11 Refine1:2:12 Density4:1:13 Force1:3:14.16 Prospect1:3:15 Regrowth1:3:16 Refine2:2:17 Force2:3:19 Prospect2:3:20 Regrowth2:3:21 Refine3:1:22 Force3:2:23 Overdrive:5:26.27 Luck4:3:17 Yield4:1:23 Unearth3:1:24 Prospect3:2:24 Force4:3:27 Overdrive2:3:28",
    Z8 = "Deposits1:5 Luck1:3:1 Density1:2:1 Yield1:3:1 Deposits2:4:1 Fracture1:3:1 Luck2:3:2 Density2:1:3 Yield2:3:4 Unearth1:3:5 Fracture2:3:6 Luck3:4:7 Density3:1:8 Yield3:4:9 Unearth2:3:10 Fracture3:4:11 Refine1:3:12 Density4:1:13 Force1:3:14.16 Prospect1:3:15 Regrowth1:3:16 Refine2:3:17 Force2:3:19 Prospect2:3:20 Regrowth2:3:21 Refine3:2:22 Force3:2:23 Overdrive:5:26.27",
    Z9 = "Deposits1:5 Luck1:3:1 Density1:2:1 Yield1:3:1 Deposits2:4:1 Fracture1:3:1 Luck2:3:2 Density2:1:3 Yield2:3:4 Unearth1:3:5 Fracture2:3:6 Luck3:4:7 Density3:1:8 Yield3:4:9 Unearth2:3:10 Fracture3:4:11 Refine1:3:12 Density4:1:13 Force1:3:14.16 Prospect1:3:15 Regrowth1:3:16 Refine2:3:17 Force2:3:19 Prospect2:3:20 Regrowth2:3:21 Refine3:2:22 Force3:2:23 Overdrive:5:26.27",
    Z10 = "Deposits1:5 Luck1:3:1 Density1:1:1 Yield1:3:1 Deposits2:4:1 Fracture1:3:1 Luck2:3:2 Density2:1:3 Yield2:3:4 Unearth1:3:5 Fracture2:3:6 Luck3:4:7 Density3:1:8 Yield3:4:9 Unearth2:3:10 Fracture3:4:11 Refine1:3:12 Density4:1:13 Force1:3:14.16 Prospect1:3:15 Regrowth1:3:16 Refine2:3:17 Density5:1:18 Force2:3:19 Prospect2:3:20 Regrowth2:3:21 Refine3:2:22 Density6:1:23 Force3:2:24 Density7:1:28 Overdrive:5:27.29",
    Z11 = "Deposits1:3 Luck1:5:1 Density1:1:1 Yield1:2:1 Deposits2:1:1 Fracture1:4:1 Prospect1:6:1 Luck2:12:2 Unearth1:2:3 Yield2:1:4 Deposits3:1:5 Fracture2:10:6 Prospect2:1:7 Assay1:3:7 Luck3:1:8 Density2:1:9 Yield3:2:10 Deposits4:1:11 Fracture3:1:12 Prospect3:12:13 Assay2:10:14 Luck4:18:15 Unearth2:8:16 Yield4:1:17 Deposits5:1:18 Fracture4:16:19 Prospect4:20:20 Assay3:1:21 Luck5:8:22 Density3:1:23 Yield5:2:24 Force1:6:25 Fracture5:6:26 Prospect5:2:27 Assay4:14:28 Luck6:24:29 Unearth3:1:30 Yield6:3:31 Force2:15:32 Fracture6:20:33 Windfall1:4:34 Assay5:5:35 Luck7:1:36 Density4:1:37 Yield7:1:38 Force3:1:39 Fracture7:2:40 Windfall2:12:41 Assay6:22:42 Luck8:15:43 Unearth4:12:44 Yield8:3:45 Force4:25:46 Windfall3:1:48 Assay7:1:49 Luck9:6:50 Density5:1:51 Yield9:1:52 Force5:8:53 Windfall4:20:54 Assay8:12:55 Luck10:30:56 Unearth5:20:57 Yield10:2:58 Force6:30:59 Windfall5:6:60 Assay9:4:61 Refine1:8:62 Density6:1:63 Overdrive1:1:64.62 Force7:1:65 Windfall6:28:66 Tempo1:10:67 Refine2:1:68 Motherlode1:1:69 Overdrive2:20:70 Force8:18:71 Windfall7:2:72 Tempo2:1:73 Refine3:16:74 Motherlode2:6:75 Overdrive3:3:76 Force9:5:77 Windfall8:10:78 Tempo3:18:79 Refine4:5:80 Motherlode3:15:81 Overdrive4:25:82 Force10:12:83 Regrowth1:6:84 Tempo4:5:85 Refine5:24:86 Motherlode4:1:87 Awakening1:1:89.88 Regrowth2:1:90 Tempo5:25:91 Refine6:1:92 Motherlode5:24:93 Awakening2:12:94 Regrowth3:15:95 Refine7:30:97 Density7:1:98 Awakening3:4:99 Regrowth4:4:100 Refine8:10:101 Awakening4:20:103 Regrowth5:20:104 Awakening5:8:106",
    Z12 = "Deposits1:2 Yield1:3:1 Prospect1:5:1 Motherlode1:1:1 Unearth1:3:1 Awakening1:1:1 Luck1:4:2 Assay1:4:2 Refine1:7:2 Density1:1:4.3.5 Fracture1:3:6 Force1:5:6 Tempo1:4:6 Luck2:10:7 Assay2:9:8 Windfall1:5:9 Prospect2:10:10 Deposits2:1:10 Regrowth1:3:10 Awakening2:6:12.11.13 Yield2:4:15.14.16 Unearth2:7:17 Motherlode2:3:18 Regrowth2:8:19 Force2:12:20 Fracture2:9:20 Overdrive1:2:20 Refine2:14:21 Luck3:8:21 Assay3:6:21 Density2:1:23.22.24 Force3:20:25 Fracture3:6:26 Tempo2:10:27 Windfall2:11:28 Luck4:16:29 Assay4:15:30 Prospect3:4:31 Unearth3:3:31 Awakening3:2:33.32.34 Yield3:5:36.35.37 Motherlode3:7:38 Deposits3:1:39 Tempo3:6:40 Force4:8:40 Fracture4:15:40 Luck5:6:41 Refine3:4:41 Windfall3:8:41 Density3:1:42.43 Awakening4:4:45.44.46 Yield4:4:48.47.49 Regrowth3:12:50 Prospect4:14:50 Fracture5:7:51 Overdrive2:10:51 Force5:28:51 Assay5:8:52 Luck6:25:52 Refine4:24:52 Unearth4:10:53 Motherlode4:1:53.54 Deposits4:1:54 Fracture6:18:55 Overdrive3:6:56 Force6:10:57 Assay6:24:58 Luck7:12:59 Refine5:10:60 Density4:1:62.61.63 Awakening5:10:65.64.66 Windfall4:22:67 Luck8:14:68 Refine6:18:69 Prospect5:8:70 Regrowth4:6:70 Force7:30:71 Tempo4:16:71 Overdrive4:16:71 Yield5:3:73.72.74 Motherlode5:3:75 Deposits5:1:75.76 Regrowth5:2:76 Awakening6:3:78.77.79 Windfall5:7:80 Assay7:5:80 Luck9:20:80 Density5:1:82.81.83 Overdrive5:4:84 Force8:14:84 Tempo5:3:84 Windfall6:26:85 Assay8:16:86 Luck10:9:87 Deposits6:1:88 Prospect6:18:88 Fracture7:5:89 Force9:24:90 Tempo6:20:91 Yield6:5:93.92.94 Regrowth6:16:95 Motherlode6:8:95.96 Unearth5:6:96 Awakening7:6:98.97.99 Refine7:28:100 Luck11:30:100 Density6:1:102.101.103 Force10:16:104 Fracture8:12:104 Overdrive6:22:104 Refine8:6:105 Windfall7:10:105.106 Unearth6:18:107 Motherlode7:12:107 Awakening8:10:109.108.110 Refine9:20:112.111 Density7:1:113.114 Awakening9:3:115",
    Z13 = "Koi1:1 Kitsune1:1:1 Motherlode1:1:1 Awakening1:1:1 Yield1:2:2 Luck1:5:2 Deposits1:1:3 Prospect1:6:3 Force1:8:4 Fracture1:4:4 Assay1:5:5.6 Density1:1:7.8 Tempo1:5:9.10 Koi2:4:12.11.13 Luck2:12:14 Refine1:6:14 Density2:1:14 Awakening2:2:14 Overdrive1:4:14 Luck3:7:15 Refine2:15:16 Unearth1:4:17 Regrowth1:5:17 Force2:15:18.19 Windfall1:6:20.21 Motherlode2:6:22.23 Fracture2:8:24 Awakening3:5:24 Kitsune2:4:25 Deposits2:2:26 Tempo2:9:27.28 Koi3:6:30.29.31 Yield2:5:32 Prospect2:12:32 Unearth2:8:32 Force3:21:32 Assay2:8:33 Luck4:18:33 Refine3:9:33 Density3:1:34.35 Overdrive2:8:36 Fracture3:11:36 Assay3:12:37.38 Kitsune3:8:39 Regrowth2:9:40 Motherlode3:2:40 Awakening4:8:41.42 Koi4:1:43.44.45.46.47 Windfall2:13:48 Luck5:11:48 Density4:1:48 Force4:13:48 Awakening5:4:48 Windfall3:10:49 Luck6:22:50 Prospect3:7:51 Deposits3:1:51 Unearth3:9:51 Force5:26:52 Tempo3:12:53 Refine4:20:54.55 Motherlode4:1:56.57 Regrowth3:11:58 Fracture4:7:59.60 Yield3:3:61 Kitsune4:5:61 Assay4:10:61 Prospect4:11:62.63 Awakening6:4:64 Koi5:8:68.65.66.67.69 Refine5:8:70 Assay5:17:70 Density5:1:70 Overdrive3:13:70 Fracture5:16:70 Luck7:9:71.72 Motherlode5:4:73 Unearth4:6:73 Overdrive4:11:74 Force6:18:74.75 Fracture6:10:75 Yield4:5:76 Kitsune5:1:76 Windfall4:19:76 Regrowth4:7:77.78 Awakening7:7:80.79.81 Koi6:6:85.82.83.84.86 Luck8:15:87 Deposits4:2:87 Prospect5:20:87 Tempo4:8:87 Awakening8:12:87 Refine6:22:88 Assay6:7:88 Density6:1:89.90 Force7:32:91.92 Refine7:12:93 Assay7:13:94 Motherlode6:6:95 Unearth5:19:95 Overdrive5:20:96 Yield5:6:97 Kitsune6:10:98 Deposits5:1:99.100 Fracture7:14:101 Koi7:10:104.102.103.105 Windfall5:9:106 Yield6:3:106 Regrowth5:14:106 Force8:22:106 Windfall6:24:107 Luck9:24:108 Motherlode7:9:109 Tempo5:18:110 Refine8:26:111.112 Density7:1:113 Awakening9:2:114 Koi8:1:116.115.117",
    Z14 = "Clam1:1 Yield1:3:1 Force1:6:2 Density1:1:3 Deposits1:3:4 Motherlode1:1:5 Clam2:8:6 Luck1:3:7 Density2:1:7 Awakening1:1:7 Yield2:4:8 Clam3:10:9 Tempo1:3:10 Luck2:14:11 Assay1:3:12 Prospect1:3:12 Awakening2:3:13 Luck3:8:14 Windfall1:4:15 Clam4:1:16 Force2:12:12 Tempo2:5:17 Yield3:5:18 Assay2:13:19 Refine1:4:20 Density3:1:20 Fracture1:5:20 Awakening3:2:22 Luck4:15:23 Windfall2:10:24 Refine2:11:25 Regrowth1:6:26 Overdrive1:5:27 Force3:14:21 Awakening4:7:28 Luck5:8:29 Assay3:7:30 Refine3:4:31 Clam5:10:32 Fracture2:9:33 Force4:22:34 Tempo3:8:35 Yield4:6:36 Windfall3:12:37 Refine4:12:38 Motherlode2:3:39 Density4:1:39 Prospect2:14:39 Overdrive2:12:40 Force5:11:41 Awakening5:8:42 Luck6:13:43 Assay4:11:44 Refine5:9:45 Regrowth2:23:46 Deposits2:1:47 Unearth1:5:48 Fracture3:12:49 Tempo4:14:51 Luck7:14:52 Windfall4:20:53 Refine6:14:54 Motherlode3:5:55 Clam6:1:56 Prospect3:8:57 Overdrive3:10:58 Force6:27:50 Awakening6:5:59 Yield5:2:60 Assay5:8:61 Refine7:11:62 Motherlode4:1:63 Density5:1:64 Unearth2:11:65 Fracture4:13:66 Force7:20:67 Awakening7:5:68 Luck8:16:69 Windfall5:10:70 Refine8:16:71 Motherlode5:8:72 Deposits3:3:73 Prospect4:20:74 Overdrive4:16:75 Force8:20:76 Tempo5:5:77 Luck9:16:78 Assay6:20:79 Refine9:6:80 Motherlode6:3:81 Density6:1:82 Unearth3:14:83 Fracture5:15:84 Awakening8:2:86 Yield6:4:87 Windfall6:25:88 Refine10:18:89 Motherlode7:10:90 Clam7:8:91 Prospect5:11:92 Overdrive5:13:93 Force9:23:85 Tempo6:17:94 Luck10:16:95 Assay7:10:96 Refine11:13:97 Regrowth3:17:98 Density7:1:99.98 Unearth4:16:100 Fracture6:16:101 Awakening9:12:103 Clam8:1:108.104.105.106.107.109.110.111",
    Z15 = "Rootlines1:1 Yield1:2:1 Density1:1:1 Force1:4:1 Windfall1:3:2 Deposits1:4:3 Force2:6:4 Luck1:4:5 Refine1:5:5 Motherlode1:1:6 Force3:8:7 Fracture1:3:7 Assay1:4:8 Yield2:3:9 Prospect1:14:10 Force4:6:11 Tempo1:2:12 Luck2:4:13 Rootlines2:6:14.15 Awakening1:1:16 Overdrive1:2:17 Assay2:8:18 Refine2:10:19 Density2:1:19 Force5:10:20 Fracture2:4:21 Luck3:7:22 Windfall2:14:23 Motherlode2:2:24 Awakening2:2:25 Tempo2:9:26 Assay3:3:27 Yield3:4:28 Unearth1:20:29 Force6:14:30 Overdrive2:10:31 Rootlines3:9:32.33 Regrowth1:20:34 Force7:5:35 Fracture3:7:36 Luck4:5:37 Refine3:5:37 Density3:1:38 Awakening3:1:39 Tempo3:4:40 Assay4:10:41 Windfall3:8:42 Motherlode3:8:43 Force8:16:44 Overdrive3:4:45 Luck5:9:46 Yield4:5:47 Prospect2:19:48 Force9:6:49 Fracture4:11:50 Luck6:11:51 Rootlines4:1:52.53 Awakening4:4:54 Tempo4:6:55 Assay5:9:56 Refine4:13:57 Density4:1:57 Force10:18:58 Fracture5:4:59 Luck7:4:60 Windfall4:12:61 Unearth2:26:62 Force11:13:63 Overdrive4:13:64 Luck8:12:65 Refine5:10:66 Motherlode4:1:67 Awakening5:6:68 Tempo5:4:69 Assay6:12:70 Yield5:3:71 Rootlines5:11:72.73 Fracture6:13:74 Luck9:5:75 Refine6:15:76 Density5:1:77 Force12:10:77 Overdrive5:5:78 Luck10:13:79 Windfall5:11:80 Motherlode5:6:81 Awakening6:6:82 Tempo6:14:83 Assay7:4:84 Refine7:12:85 Deposits2:3:86 Force13:14:87 Fracture7:10:88 Luck11:10:89 Refine8:13:90 Density6:1:91 Rootlines6:1:92.93 Luck12:8:94 Windfall6:22:95 Regrowth2:26:96 Awakening7:8:97 Overdrive6:16:97 Assay8:12:98 Refine9:7:99 Motherlode6:4:100 Force14:10:101 Tempo7:5:102 Luck13:11:103 Yield6:7:104 Prospect3:23:105 Awakening8:3:106 Fracture8:7:107 Luck14:8:108 Refine10:14:109 Rootlines7:10:110.111 Overdrive7:6:112 Assay9:10:113 Windfall7:11:114 Motherlode7:9:115 Force15:15:115 Tempo8:8:116 Luck15:12:117 Refine11:14:118 Density7:1:119 Awakening9:14:120 Fracture9:11:121 Rootlines8:1:124.122.123.125.126",
    Z16 = "Frostcarve1:1 Windfall1:8:1 Motherlode1:1:1 Overdrive1:3:1 Luck1:5:2 Refine1:6:2 Deposits1:3:3 Force1:6:4 Fracture1:2:4 Unearth1:5:5 Assay1:5:5 Yield1:5:6 Density1:1:7 Force2:4:8 Tempo1:3:9 Awakening1:1:9 Prospect1:5:11.10.12 Frostcarve2:1:13 Overdrive2:4:15.14.16 Windfall2:7:17.18 Motherlode2:4:18 Overdrive3:5:18.19 Luck2:6:20 Refine2:8:20 Regrowth1:11:21 Force3:12:22 Fracture2:6:22 Luck3:10:23 Assay2:6:23 Refine3:12:24 Deposits2:2:25 Force4:9:26 Tempo2:7:27 Fracture3:4:27 Prospect2:11:28 Luck4:8:28 Assay3:10:29 Yield2:6:30 Density2:1:31 Force5:14:32 Tempo3:6:33 Fracture4:4:34 Awakening2:4:34 Unearth2:3:37.35.36.38 Frostcarve3:4:39 Awakening3:3:41.40.42.43 Windfall3:18:44.45 Motherlode3:7:45 Overdrive4:4:45.46 Luck5:11:47 Refine4:9:47 Deposits3:2:48 Force6:5:49 Fracture5:10:49 Luck6:9:50 Assay4:8:50 Refine5:14:51 Motherlode4:1:52 Force7:15:53 Tempo4:4:54 Fracture6:4:54 Unearth3:11:55 Luck7:12:55 Assay5:11:56 Yield3:7:57 Density3:1:58 Force8:12:59 Tempo5:7:60 Fracture7:12:61 Awakening4:5:61 Prospect3:11:64.62.63.65 Frostcarve4:1:66 Overdrive5:13:68.67.69.70 Windfall4:15:71.72 Motherlode5:8:72 Overdrive6:5:72.73 Luck8:10:74 Refine6:10:74 Regrowth2:18:75 Force9:8:76 Fracture8:4:76 Luck9:14:77 Assay6:9:77 Refine7:16:78 Motherlode6:2:79 Force10:13:80 Tempo6:11:81 Fracture9:7:81 Prospect4:14:82 Luck10:11:82 Assay7:13:83 Yield4:6:84 Density4:1:85 Force11:18:86 Tempo7:8:87 Fracture10:10:88 Awakening5:9:88 Unearth4:9:91.89.90.92 Frostcarve5:7:93 Awakening6:4:95.94.96.97 Windfall5:15:98.99 Density5:1:99 Overdrive7:7:99.100 Luck11:15:101 Refine8:12:101 Regrowth3:17:102 Force12:14:103 Fracture11:7:103 Unearth5:7:104 Assay8:10:104 Refine9:18:105 Density6:1:106 Force13:10:107 Tempo8:6:108 Awakening7:7:108 Prospect5:15:110.109.111 Frostcarve6:3:112 Overdrive8:6:114.113.115 Windfall6:18:116.117 Motherlode7:8:117 Overdrive9:9:117.118 Luck12:12:119 Refine10:13:119 Density7:1:120 Force14:15:121 Awakening8:1:121 Unearth6:11:122.123 Frostcarve7:8:124 Awakening9:11:126.125 Frostcarve8:1:128.127.129",
    Z17 = "Motherlode1:1 Deposits1:2:1 Unearth1:6:2 Regrowth1:6:3 Windfall1:4:4 Luck1:4:4 Yield1:3:4 Refine1:5:4 Density1:1:4 Force1:5:4 Overdrive1:2:4 Fracture1:3:4 Awakening1:1:4 Windfall2:8:5 Luck2:7:6 Yield2:4:7 Assay1:3:8 Motherlode2:5:9.8.10 Tempo1:2:10 Overdrive2:8:11 Fracture2:3:12 Awakening2:5:13 Luck3:11:16.14.15 Refine2:9:17 Deposits2:1:18.17.19 Force2:9:19 Fracture3:10:20.21.22 Windfall3:11:23 Assay2:7:24 Unearth2:8:25.24.26 Force3:13:26 Awakening3:2:27 Luck4:9:28 Refine3:6:29 Prospect1:14:30.29.31 Tempo2:8:31 Overdrive3:6:32 Luck5:8:33 Refine4:10:34 Density2:1:35.34.36 Force4:10:36 Fracture4:8:37 Yield3:6:38 Assay3:5:39 Motherlode3:8:40.39.41 Force5:11:41 Awakening4:3:42 Luck6:11:43 Refine5:11:44 Regrowth2:8:45.44.46 Tempo3:7:46 Fracture5:4:47 Windfall4:9:48 Assay4:9:49 Motherlode4:1:50.49.51 Force6:15:51 Overdrive4:10:52 Luck7:10:53 Refine6:14:54 Deposits3:3:55.54.56 Force7:12:56 Awakening5:7:57 Luck8:11:58 Refine7:12:59 Density3:1:60.59.61 Tempo4:5:61 Fracture6:12:62 Windfall5:10:63 Assay5:8:64 Prospect2:19:65.64.66 Force8:13:66 Overdrive5:6:67 Luck9:15:68 Refine8:13:69 Unearth3:20:70.69.71 Force9:18:71 Awakening6:3:72 Windfall6:14:73 Assay6:12:74 Motherlode5:5:75.74.76 Tempo5:5:76 Fracture7:10:77 Luck10:12:78 Refine9:9:79 Density4:1:80.79.81 Force10:14:81 Overdrive6:16:82 Luck11:12:83 Refine10:14:84 Regrowth3:20:85.84.86 Tempo6:12:86 Awakening7:9:87 Windfall7:12:88 Assay7:5:89 Motherlode6:1:90.89.91 Force11:14:91 Fracture8:5:92 Assay8:11:94.93 Density5:1:95.94.96 Tempo7:6:96.97 Luck12:13:98 Prospect3:23:99.98.100 Fracture9:15:100 Yield4:4:101 Deposits4:1:102.101.103 Awakening8:2:103 Refine11:15:104 Density6:1:105.104.106 Force12:21:106 Yield5:7:107 Unearth4:12:108.107.109 Overdrive7:8:109 Windfall8:13:110 Regrowth4:12:111.110.112 Tempo8:7:112 Assay9:12:113 Motherlode7:10:114.113.115 Awakening9:13:115 Density7:1:117.116.118 Colossus:11:119:1",
}

local RAW_COSTS = {
    Z1 = { base = 1.25, NodeCount = "BCDb~ETDD", Luck = "KEDD~C0o", NodeLevel = "~Cvj", OreYield = "KPFD~EKD", NodeHealth = "KeFF~EfEGy", Unearth = "~De~Eqa", Prospect = "~EbxI", },
    Z2 = { base = 5.3, Luck = "BCCDjDD~DQWS", NodeCount = "IDDD~ChlD", NodeLevel = "S~CZ~Eh", OreYield = "IsE0~ELN", NodeHealth = "I~BxEF~Em4", Unearth = "~EE~FvI", Prospect = "~Ei~GBM", Force = "~Fu0I", },
    Z3 = { base = 9.2, NodeHealth = "BEDFmEF~CGIE", NodeCount = "NFDC_Ci", NodeLevel = "Y~Cn~ES~GA", OreYield = "NyD~D5R~Hb", Luck = "N3PC~ER~FT", Regrowth = "~CB~FnRV~HvP", Force = "~D3~G-ON2KG3", Unearth = "~Fm~HjG", Prospect = "~Hi_G", Refine = "~Hu~IxQHF", Crit = "~JTQGF", },
    Z4 = { base = 15.27, OreYield = "BCHlH9", Luck = "KCFC~BrC~DS~EU", NodeLevel = "V~CN~Ev~G1", NodeCount = "KvfDjDC", NodeHealth = "K~BfFFlG", Unearth = "~Bw~DBLG4G", Refine = "~B5~DXK~Eq9", Prospect = "~CH~DjDG~E6H", Force = "~DAyH", Regrowth = "~EH~FpI", },
    Z5 = { base = 19.74, NodeCount = "BBKE6CC", Luck = "QBCO~C0TQ~E-ED", NodeLevel = "a~Bx~Do~GL~Id", OreYield = "QyG~Da~Ebx", NodeHealth = "Q~BWNM~EwFIh", Unearth = "~BT~EdGJmF", Refine = "~FaRKG~IB", Force = "~FkcH~Hpl~Jg", Prospect = "~FP~HqIE~JoD", Regrowth = "~Fk~H3DD~JvD", Crit = "~J1HGGF", },
    Z6 = { base = 25.8, NodeCount = "BBDCtDD", Luck = "HEDD-DBrI~D28~KBC", NodeLevel = "T~CT~D5~GF~Iz", OreYield = "HmEmC~G-", NodeHealth = "H6GGYGR~FYLI", Unearth = "8aED~E1W~IO", Refine = "~Ey~F8K~HhJ", Force = "~F2XIpxIHmK~KNF", Prospect = "~FW~G_HHzFJ~KG", Regrowth = "~F2~HPHG0F", Crit = "~IuZqHFEYD", },
    Z7 = { base = 31.61, NodeCount = "BCED1GF", Luck = "KEED~B3~ENs~GNGG~IB~KmC", NodeLevel = "X~CI~EJ~GC~I4", OreYield = "KpJ~FuD~KK", NodeHealth = "K~BSHb~F9GI~HUJJ", Unearth = "~BN~FzCE~HFE~KO", Refine = "~Gj~H1M~JCy", Force = "~HvZHJ~J5JHDQRD", Prospect = "~HP~IZGF~KEBKb", Regrowth = "~Hv3ES~KEC", Crit = "~KRFFGDODD", },
    Z8 = { base = 37.81, NodeCount = "BCEEEE~Br~C78", Luck = "TEEE~FJCD~HNEB", NodeLevel = "e~Bx~Da~GE~H0", OreYield = "TrTX~GPbK~IJBC", NodeHealth = "T~ESlQ~HGCE~IUHF", Unearth = "~EP~G2LD~INB", Refine = "~HU6BsiEQD", Force = "~IpFB1EELC", Prospect = "~IZ9BUCC", Regrowth = "~IptBWBC", Crit = "~J8HFDF", },
    Z9 = { base = 43.68, NodeCount = "BBCDDCyEC", Luck = "MDDD~Bu50~E4IW", NodeLevel = "X~B5~DT~FV~Ih", OreYield = "MnFE~D-GJ~F-JD", NodeHealth = "M~BMFb~EmII~GVFF", Unearth = "~BH~EPBS~GNC", Refine = "~Fk~GqHEiEEV", Force = "~GlVMFYFDQ", Prospect = "~GQ8CCcC", Regrowth = "~GlrCCbC", Crit = "~IPHFQF", },
    Z10 = { base = 48.29, NodeCount = "fCBBC~CNGHG", Luck = "~BAII~DBGH~E7FFF", NodeLevel = "B~BL~CY~Dp~Ey~Gc~Hz", OreYield = "~BhJJ~DsHG~FVGFG", NodeHealth = "~CpJI~ESIJ~GPIJI", Unearth = "~D_FG~FrFF", Refine = "~GxII~ISHH~JsH", Force = "~HOII~IsHH~J-G", Prospect = "~HiEY~I-EE", Regrowth = "~IDEE~JdFE", Crit = "~KMEFDE", },
    Z11 = { base = 53.73, NodeCount = "~BFBAX~Cn~Dnr", Luck = "B*EpCBBBABCBBAC~Dj~C0ABABAABAB*DBAABA~ESBBABABA~EO*FB*FB*JCA~Hd~GOAAB*GB*Ev*DBA~GP*SB*K", NodeLevel = "X3_~DS~E9~HG~Ll", OreYield = "~BJB~C_jD~EtXCqBC~Hi~HYCB~Ii~IIC", NodeHealth = "mCDC2CBBCBBBBB~EO~C6WABABABBAABBABB~E0DCDCD~EqBACACABABBCABABCXBC~HBI", Prospect = "7DCCCD~DW~C2BABBABABABBj*EBAAB*FB*F~FgB", Unearth = "~BnV~DMBABABAB~GL~GJ*HB*DpB*MB*F", Assay = "~COCCiBBBBABBBB~Fa~EOABABAABABABAB~GABBBB~FnB*EB*DB*GBB*D~IM~GzABAABAB*EkAAB", Force = "~EYCCCBC~EdABABBABABBAABB~HX~F_CAAB*DBAABAABAABAABAACA~HKBBBCABB~Gn*FB*FB*DC*HB*EB~J0~IJ*GB*GC*D~JbAABA~JOAB*HBA", Windfall = "~FoBBBRBABABABABAA~II~GYAAB*EBAB*DB*EB~HiABBAC~Hl*DB*EB*DCAB*DB*GBA~JtC~I-BABAABAAB", Refine = "~HcBBBBDBB~J2~IZABAABBAABAABAAB~J2CBDC~JKAB*DBAB*EBAB*EBAAB~Ls~JmAB*EB*FB*DB*FB*DBAAhAAB*DBCA", Crit = "~JA~IMABABABACABAABABABAA~J8DD~I7*DBAB*EB*GB*DBAA", Tempo = "~IIAABAABAAB~KQ~Ip*GB*GB*D~J6BAAB~JI*IB*OB", Lode = "~JY~JGBAABBLABABABABABABAB~K-~JG*X", Regrowth = "~JxB*E~LT~JxAAB*L~KzBAA~J1*T", Awaken = "~K0~J6*IBAA4*D~J0*T7BBABBAC", },
    Z12 = { base = 63.75, NodeCount = "VA~CO~E7~Gi~H8~JA", OreYield = "mBB~C0CCB~FBBBAB~GECBA~IFAB~JUABAA", Prospect = "BB*D~BbAABAABAAB~EfBAAe*KBAA~HJAABABAArAB*P", Lode = "q~B4CC~DzBABBAB~GrdBB0BABBABA-*L", Unearth = "TAA~CFABABAA~EQAA~Fs*J~Iy*Fa*R", Awaken = "~BZLAABAA~E9Dl*D~Gt*J~IJBAX*F9*J~LaBB", Luck = "0*D1*J~DJAABAABB0*FB*FCDAA7*Fh*LB*Mn*L~HU*N~HL*T~Ir*I~IJ*d", Assay = "0ABA4BAABAABA~DYBCBBBZBAAB*EB*DCA~F7AAFABAB~F5B*EB*IB*DB*E~IFABBAI*EBAAB*H", Refine = "7CBBBBB~CmABBBBABBABBAC~FTBCBOABAABACAABAABAABAABAABAkABABAABABhB*EB*DB*DB*D~IY*DB*EB*FB*EB*EBAB~KMABABA~JeAB*GB*GB*D", NodeLevel = "~BG~Db~FH~Gp~H7~JL~KS", NodeHealth = "~BlAB8BABABABA~EBBBABAS*EB*DB*F~FzABACBA~Fu*HC*FB*D~JFBABAiB*DB*DBAA", Force = "~BuBABBeABBABABABAA~DVBABABABAB*DBABABAA~Ew*FBAh*EC*JB*LB2*HCAr*FB*HB*P~IOAAB*KG*QB*G~Jc*P", Tempo = "~BdABA~DwABAABABAA~E3AB*D~HF*NBA~I0AA~IM*DB*P", Windfall = "~CKBBBB~D3BBAACABABA9BBAABBA~G7AAB*DB*DB*DB*DBAAyBBABABR*FB*EB*GB*EBAA~J5AABAAB*D", Regrowth = "~B1AAT*DBABA~FE*L~HX*FcAQ*P", Crit = "~DLC~FoAD*DBBAAzAC*Dk*FB*FB*D~Im*Ds*RB*D", },
    Z13 = { base = 73.94, Koi = "B~Bb*D~DX*DBA~Fj4*H~H3B*E~I-*J~LC", Kitsune = "U~DaAAB~EbBBABCBB~GWBBAB~Icj*J", Lode = "f~DDBBBAB~FLA~HBaABC~I_*FBBABABABA", Awaken = "y~CkDoABAA~Em*H~GcABBT*D1AB*E~Hd*DB*H~LCA", OreYield = "zA~ENBACB~HGBB~IZACAA~J1ABAABGAA", Luck = "j*E~Bp*IBABtBYBABA8ABAB*N~FT*Kl*GB*O~Hr*HBU*O~JG*X", NodeCount = "1~EDB~G0~IpA~J3", Prospect = "bABABA~DzAABAABBAABA~Ga*EBAH*FB*E~H0*GB*GB*F", Force = "iBBBBBBB~C6BBABABBBAACAABe*EB*JC*F~F-AAB*EBGABA~F1*GB*JB*HB~HlAB*JB*F9AB*df*IB*M", NodeHealth = "2BAB~DeABBABAA~EkAABAB*EB~GsB*EByB*EB*EB*DBL*EB*E~JA*FB*FBA", Assay = "~BEABBA~D9AABABBA1AB*DBABABA~Gk*DB*DBAB*DB*FB*EBA~IZAB*DBjAAB*GBAA", NodeLevel = "7~CV~EQ~FY~HC~Ie~J2", Tempo = "~BfBABA~DgAB*DBBA~GI*L~IM*FBA4*EB*M", Refine = "~B4CDCCCiBBBBBBBBBBBBBB~D9BABBABBA~GEABAABBAABAABAABABAAnABABABA-B*DB*DB*EB*DBAAB~I-B*DB*DBAAGB*EB*FB*DB*HBA", Crit = "~CcDDD~EvABAABAB~HW*DB*GBAQ*FB*E~ItAAB*Q", Unearth = "~C-ABB3*DBABA~GR*I~IC*F_*S", Regrowth = "~DUBBBA~E8B*H~GY*K~IO*G4*N", Windfall = "~DeCBBBB~FDABABABBADABA~GUBBABBABAB~HvAB*DB*DBAAB*DBA~JVBABAABAA~JBAAB*EB*FB*EB*E", },
    Z14 = { base = 83.81, Clam = "C~BD*HsABBAB*DB~DZ9*J~HR~JM*EBAA~LA", OreYield = "BAB~CGABB~DoBBBC~FjABDBA~HdB~JvAAB", Force = "SCCBCC~CuBABABBABABA~EjB*DBAAB*F~Ej*GB*HB*DCAA~GEBB*EB*DP*HC*S~Hm*JB*IB~Hi*T~JGAAB*T", NodeLevel = "b~CH~Dp~Fk~HR~Id~Jz", NodeCount = "~BaAA~HA~IkBA", Lode = "~Bs~FdBA~GjABAA~Hv~HY*H8BBRBABABBABA", Luck = "~CFAA~BrBBABBBABBBABB3ABABABA~EA*FBH*DB*Dm*H~GB*FB*Gg*N_*Pe*DB*L~JG*P", Awaken = "~CFMsC~EmA~EVAAB*D~F_*DB*D7ABAB3ABAA~JtAS*IBAA", Tempo = "~CKCDtBBAA~FCAAB*DB~GPB*LB~IBAABA~JD*Q", Assay = "~C6CCNBABABABBAACA~E0BABABA~GJAB*EBBABzAAB*DB0*FB*EB*GBA~JaB*DB*E", Prospect = "~DACC~GEB*FB*EBAv*GB5*GB*M~JT*K", Windfall = "~DPDCDyAABABABAA-BABABAABBAA~GTAAB*EB*FB*EB~H2*DBAABAA6*HB*GB*FB*D", Refine = "~D0DCEMBBBABABBABiBBBJBABABABAAGB~GWABABABBA~GVAABAABAAB*DBbBAABAABABAsAAB*EBAAB*EWB*DCy*DB*EB*EB*DcAB*DB*DBAA", NodeHealth = "~EbCCBCPABABABAE~GiAABAB*DBAA-*DC*FBBA~I-B*EBBAAB*DB6B*EB*EBABAA", Regrowth = "~E9AF*D~GQ*RC*E~JaAB*O", Crit = "~E5BABD-BABAB*DBAAtBAB*G6AAB*DB*I~JM*HB*E", Unearth = "~HA*Eq*K~JB*N8*P", },
    Z15 = { base = 94.42, Rootlines = "h~CUB*DB~D8*EB*D~GZSAAB*EBAA~Js~JUAAB*G~LW", OreYield = "cB~CkCB~EnBBB~GAEBBB~HsBA~KEAABABA", NodeLevel = "B~DQ~E1~GP~Hi~Ir~KL", Force = "oDBC~AbBABBA~BnBAABABAUABABA~DWBBABBBABAiAB*EBAAB*DaAABAhB*HB*DBAAkB*EoBAABAAB*EB*FWAB*FB*DBv*GBAAk*FB*GB8*Jn*O", Windfall = "~BTBC~DrBBBBABBABBBAB~FTBABBABB~GlAB*DBABAAB~H2BAB*DBABA5*DB*DB*DB*DBD*EtB*DB*DBA", NodeCount = "~BU*D~I0BA", Luck = "~Bj*D~CjBBB~D1AC*DBn*E8AB*GR*K~G2*D~Gx*LZB*Dk*Mk*GBAAb*Ho*K~JP*Hf*L", Refine = "~BZCCBC~C0BBBBBBBBB~EfBBAB~FsAABBAABABABA~G5BABABABAB~G5ABABAAB*DBAAB~H_BAABABABAABEBABAABAABAAB3AB*DBP*DB*DB*DBAPAB*DB*EBAA", Lode = "~CJ~EQCc*H~HnLBABBA~JVBBB~JLBBABABBB", NodeHealth = "~CVBB~DnBBB~ErBABABA7*DBABAABA~G0BAAHABAAB*EBAA~IOABABBABAB_AABAAB~KlBAAB*EBB", Assay = "~CZBBBaBBBBBAB~ESBByAABAABAABwAAB*DBA-AB*DB*F~IPBAA5*EB*EBAeAB*DB*D", Prospect = "~CJBBBBBBBABBBAB~FhAAB*EB*EB*EB~JY*EB*R", Tempo = "~CxB~D8ABABABAB~FOABAcAB*D~HKAABr*HB*F~Jb*EG*H", Awaken = "~DT~EdC~FtOAAC~HA*EB~ICABABA0*DBAAB7ABTAB*GB*E", Crit = "~DIC~EQABBBABAAB~FeBAB~GqAAB*DBAB*D~H4ABAA~I6*GB*EB*DkB*E", Unearth = "~EMBAAB*DB*DBAABAABE~Gv*HB*NB*D", Regrowth = "~Eh*DE*P~JK*Z", },
    Z16 = { base = 105.31, Frostcarve = "S~DA~Eq*D~G09*G~J9AA8*HZ", Windfall = "BBBBBBAB~CiCBBCBC~EZAB*DBABABAABAABA~GOBAABAABAABAABA~HYAAB*EB*FB~JgB*EB*DB*DBAAB", Lode = "z~CcCCC~EUBABABA~FuZ*H2B~JPABBABBA", Crit = "fBB~CKCBBWBBBB~E1BAA~GB*KCAQB*D~IT*FB~JfB*E~JZ*I", Luck = "~BA*E~DGBABABKB*DBAABAp*DB*DoBAAB*DCAAU*IJ*L~GU*J~GK*NX*K~IR*O~Jr*L", Refine = "4BCBBC~C9CBBBCBBNBABBABABBAB~E1ABABBABB~EwABAABAABAABDA~GUABAABABAA~GGB*DB*DB*EBA~IbAAB*DB*DB~IQB*FB*EB*F~JnABAAB*DB*D", NodeCount = "~BaAA~ELB~FeA", Force = "~BABABBAqBAB~C7ABABCAABABAnBBABABAAg*DB*EB*EoB*DE*HB*G~F-*LG*HS*M1*KB*G~IX*DB*Ju*J~KWAAB*L", NodeHealth = "~BVB~DgBCABATABAw*DPAABAABACAdBAAm*DBB*DBAAg*D~GU*G~HmAB*DB*DwB*F", Unearth = "~Bi*E~E3AAU*HCAA~Ht*It*G~Kl*K", Assay = "~BiABAB~DsBABBCGAAB*DBAB~FGAABAABAF*DB*DBAA~GdAB*DBAA~GaAAB*GBAA~Io*DB*DBA", OreYield = "~B2BABA~EiBBBCB~F8ABCABB~HQBAABA", NodeLevel = "~Bc~ES~Fr~G9~H_~I_~KI", Tempo = "~B7BB~D4AABCBAZAB*D~FY*Dg*Gm*Kz*H~Jd*F", Awaken = "~Ct~ExAABFAA~GJABAA~HX*IjABA~JWAB*E~LQ~KjAB*I", Prospect = "~CWBBBC~D8BAABBAABAA~GFB*EBB*De*HBB*E~JV*NB", Regrowth = "~DLABABABABBA~Gc*NB*D~Ih*Q", },
    Z17 = { base = 118.01, Lode = "B~B_CBBC~D7*H~FNpBABB~Hv~I4BABBABABB", NodeCount = "VA~Db~FXAA~Ix", Unearth = "j*F~DSAAB*DB~Fn*OB*E~I_*L", Regrowth = "3*F~Ej*ECAA~G1*T~JD*L", Windfall = "~BFBCBrBCBBCBB8ABBAABADAB~EhACAABABA~FmBAABAABAA~Fn*DB*DB*EB~G7B*EB*DBA~I8AB*DB*EBA", Luck = "~BK*D5BBABABa*JBy*IPB*DBBAoC*Ja*JB*K0*OY*L~G3*L_*M", OreYield = "~BRBA~CnBCB~EvBBBAB~IvABA9ABABAB", Refine = "~BCCBCB~CrABBBBBBBVABABBSBABBBABBAuABABABABABHAB*DBAABAABAIABAABABABAB4AB*DBAAB*D~Fm*EB*D~GwAAB*DB*EBA~H4*FB*DB*E", NodeLevel = "_~D1~FH~GT~Hd~Ie~Jp", Force = "~BmBBCB~C0BAACAABBFABAAC*H-AB*FBBJ*DB*GK*FB*IQ*EB*G8*M~Fa*HB*J~Gu*NM*N~Ik*U", Crit = "~B3CfACBACBBxBABAA~Ep*EB*E-*F~GoAB*MB~Iz*H", NodeHealth = "~CICCgBBHABAABABAA~EO*DBBAAVBAA2*DB*GBg*DB*F~HJ*EpAAB*IBAA", Awaken = "~CdEABCA~DtAwAAM*G~GLABl*FBAA~ImAj*DB*I", Assay = "~CzBDdABABAB3*DBWBBB*DBA~FzBAB*DB~Fx*EB*EBA~HGABAA~HFAAB*GB~JE*EBAAB*D", Tempo = "~C0BrABAABAAq*DBAA~Fk*Ea*E8*KB_*F~I8B*F", Prospect = "~DiAABAABAAB*DB~Fv*EB*GB*EBA~H8*GB*HB*H", BigNode = "~Kx~OF~PN-xeWVVVV", },
}

-- MinePower the server asks for before a NodeLevel / Colossus tier can be bought.
M.NL_REQ = {
    Z1 = { 52, 158 },
    Z2 = { 8074.21, 64593.7, 516750 },
    Z3 = { 6888560, 55108500, 440868000, 3526940000 },
    Z4 = { 75996300000, 607971000000, 4863760000000, 38910100000000 },
    Z5 = { 41379000000000, 331032000000000, 2648260000000000, 21186000000000000, 169488000000000000 },
    Z6 = { 258273000000000000, 1778450000000000000, 12246300000000000000, 84327300000000000000, 580673000000000000000 },
    Z7 = { 769057000000000000000, 6.15245e21, 4.92196e22, 3.93757e23, 3.15005e24 },
    Z8 = { 4.92228e24, 3.1119e25, 1.96736e26, 1.24378e27, 7.86328e27 },
    Z9 = { 1.43901e28, 7.64986e28, 4.06668e29, 2.16185e30, 1.08603e31 },
    Z10 = { 1.26e31, 4.2e31, 1.4e32, 4.68e32, 1.56e33, 5.21e33, 1.74e34 },
    Z11 = { 3.44e34, 6.8e34, 1.34e35, 2.65e35, 5.22e35, 1.03e36, 1.2e36 },
    Z12 = { 5.1e37, 1.01e38, 1.99e38, 3.93e38, 7.73e38, 1.53e39, 1.78e39 },
    Z13 = { 7.65e40, 1.52e41, 2.99e41, 5.9e41, 1.16e42, 2.3e42, 2.67e42 },
    Z14 = { 1.15e44, 2.28e44, 4.49e44, 8.85e44, 1.74e45, 3.45e45, 4.01e45 },
    Z15 = { 1.73e47, 3.42e47, 6.74e47, 1.33e48, 2.61e48, 5.18e48, 6.02e48 },
    Z16 = { 2.6e50, 5.13e50, 1.01e51, 2e51, 3.92e51, 7.77e51, 9.03e51 },
    Z17 = { 3.9e53, 7.7e53, 1.52e54, 3e54, 5.88e54, 1.17e55, 1.36e55 },
}
M.BN_REQ = {
    Z17 = { [2] = 3.14e56, [3] = 7.82e56, [4] = 2.87e57, [5] = 6.47e57, [6] = 1.01e58, [7] = 1.55e58, [8] = 2.39e58, [9] = 3.69e58, [10] = 5.75e58, [11] = 8.85e58 },
}

local DIGITS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
local VALUE = {}
for i = 1, #DIGITS do
    VALUE[string.sub(DIGITS, i, i)] = i - 1
end

local function decodeCosts(raw)
    local out = {}
    for fam, text in pairs(raw) do
        if fam ~= "base" then
            local list = {}
            local i, v = 1, 0
            while i <= #text do
                local c = string.sub(text, i, i)
                if c == "~" then
                    v = VALUE[string.sub(text, i + 1, i + 1)] * 64 + VALUE[string.sub(text, i + 2, i + 2)]
                    i = i + 3
                elseif c == "*" then
                    for _ = 2, VALUE[string.sub(text, i + 1, i + 1)] do
                        table.insert(list, 10 ^ (raw.base + v * 0.01))
                    end
                    i = i + 2
                else
                    v = v + VALUE[c]
                    i = i + 1
                end
                table.insert(list, 10 ^ (raw.base + v * 0.01))
            end
            out[fam] = list
        end
    end
    return out
end

local function decodeTree(text)
    local nodes, offsets = {}, {}
    for token in string.gmatch(text, "%S+") do
        local id, pips, rest = string.match(token, "^([%w@]+):(%d+):?(.*)$")
        local parText, comp = string.match(rest, "^([%d%.]*):?(%d*)$")
        local fam = string.match(id, "@(%a+)$") or M.FAMILY[string.match(id, "^(%a+)")]
        id = string.match(id, "^(%w+)")
        local node = { id = id, fam = fam, pips = tonumber(pips), off = offsets[fam] or 0, par = {}, comp = tonumber(comp) }
        for p in string.gmatch(parText or "", "%d+") do
            table.insert(node.par, tonumber(p))
        end
        offsets[fam] = node.off + node.pips
        table.insert(nodes, node)
    end
    return nodes
end

-- Decoded on first use: an account only pays for the zone it is in.
local zones = {}
function M.zone(zk)
    local z = zones[zk]
    if z == nil and RAW_TREES[zk] then
        z = { nodes = decodeTree(RAW_TREES[zk]), costs = decodeCosts(RAW_COSTS[zk]), need = {} }
        for _, node in ipairs(z.nodes) do
            local must = node.comp and math.min(node.comp, node.pips) or node.pips
            z.need[node.fam] = (z.need[node.fam] or 0) + must
        end
        zones[zk] = z
    end
    return z
end

return M
