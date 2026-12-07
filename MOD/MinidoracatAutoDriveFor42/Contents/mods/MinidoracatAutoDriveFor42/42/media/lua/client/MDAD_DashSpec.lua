-- MDAD_DashSpec.lua -- 產生檔，不要手改：scripts/dash/build_dash.py 由 scripts/dash/spec/*.json 產生
-- （verify_local 檢查兩邊一致）。格式見 scripts/dash/spec/SCHEMA.md。
if not MDADDash then return end -- MDAD_Dash.lua 沒載成功：不建半套（HUD 退回四主題）
MDADDash.SPEC = {
 tones = {
  modern = {
   gold = {
    bg = { r = 0, g = 0, b = 0, a = 1 },
    surface = { r = 0.1216, g = 0.1216, b = 0.1216, a = 1 },
    border = { r = 0.4, g = 0.4, b = 0.4, a = 1 },
    muted = { r = 0.6196, g = 0.6196, b = 0.6196, a = 1 },
    text = { r = 1, g = 1, b = 1, a = 1 },
    accent = { r = 1, g = 0.851, b = 0.4, a = 1 },
    ok = { r = 0.4706, g = 0.7412, b = 0.451, a = 1 },
    warn = { r = 1, g = 0.549, b = 0.2, a = 1 },
    danger = { r = 0.902, g = 0.349, b = 0.302, a = 1 },
    dangerSurface = { r = 0.149, g = 0.0235, b = 0.0235, a = 1 },
   },
   ice = {
    bg = { r = 0.0157, g = 0.0314, b = 0.0431, a = 1 },
    surface = { r = 0.098, g = 0.1255, b = 0.1451, a = 1 },
    border = { r = 0.3529, g = 0.4078, b = 0.4431, a = 1 },
    muted = { r = 0.6, g = 0.6627, b = 0.698, a = 1 },
    text = { r = 1, g = 1, b = 1, a = 1 },
    accent = { r = 0.4353, g = 0.7882, b = 0.9882, a = 1 },
    ok = { r = 0.4706, g = 0.7412, b = 0.451, a = 1 },
    warn = { r = 1, g = 0.549, b = 0.2, a = 1 },
    danger = { r = 0.902, g = 0.349, b = 0.302, a = 1 },
    dangerSurface = { r = 0.149, g = 0.0235, b = 0.0235, a = 1 },
   },
   teal = {
    bg = { r = 0.0118, g = 0.0353, b = 0.0314, a = 1 },
    surface = { r = 0.0902, g = 0.1294, b = 0.1255, a = 1 },
    border = { r = 0.3451, g = 0.4157, b = 0.4118, a = 1 },
    muted = { r = 0.5922, g = 0.6706, b = 0.6627, a = 1 },
    text = { r = 1, g = 1, b = 1, a = 1 },
    accent = { r = 0.3216, g = 0.8941, b = 0.8627, a = 1 },
    ok = { r = 0.4706, g = 0.7412, b = 0.451, a = 1 },
    warn = { r = 1, g = 0.549, b = 0.2, a = 1 },
    danger = { r = 0.902, g = 0.349, b = 0.302, a = 1 },
    dangerSurface = { r = 0.149, g = 0.0235, b = 0.0235, a = 1 },
   },
   violet = {
    bg = { r = 0.0314, g = 0.0235, b = 0.0431, a = 1 },
    surface = { r = 0.1255, g = 0.1176, b = 0.1451, a = 1 },
    border = { r = 0.4078, g = 0.3882, b = 0.4431, a = 1 },
    muted = { r = 0.6588, g = 0.6392, b = 0.698, a = 1 },
    text = { r = 1, g = 1, b = 1, a = 1 },
    accent = { r = 0.7686, g = 0.6471, b = 0.9882, a = 1 },
    ok = { r = 0.4706, g = 0.7412, b = 0.451, a = 1 },
    warn = { r = 1, g = 0.549, b = 0.2, a = 1 },
    danger = { r = 0.902, g = 0.349, b = 0.302, a = 1 },
    dangerSurface = { r = 0.149, g = 0.0235, b = 0.0235, a = 1 },
   },
   mono = {
    bg = { r = 0, g = 0, b = 0, a = 1 },
    surface = { r = 0.1216, g = 0.1216, b = 0.1216, a = 1 },
    border = { r = 0.4, g = 0.4, b = 0.4, a = 1 },
    muted = { r = 0.6196, g = 0.6196, b = 0.6196, a = 1 },
    text = { r = 1, g = 1, b = 1, a = 1 },
    accent = { r = 1, g = 1, b = 1, a = 1 },
    ok = { r = 0.4706, g = 0.7412, b = 0.451, a = 1 },
    warn = { r = 1, g = 0.549, b = 0.2, a = 1 },
    danger = { r = 0.902, g = 0.349, b = 0.302, a = 1 },
    dangerSurface = { r = 0.149, g = 0.0235, b = 0.0235, a = 1 },
   },
  },
  retro = {
   amber = {
    bezel = { r = 0.1412, g = 0.1294, b = 0.1176, a = 1 },
    face = { r = 0.0667, g = 0.0471, b = 0.0314, a = 1 },
    ink = { r = 1, g = 0.7176, b = 0.3373, a = 1 },
    inkDim = { r = 0.498, g = 0.3725, b = 0.2157, a = 1 },
    needle = { r = 0.9725, g = 0.3098, b = 0.1843, a = 1 },
    redline = { r = 0.902, g = 0.349, b = 0.302, a = 1 },
    lcdBg = { r = 0.0784, g = 0.0314, b = 0.0039, a = 1 },
    lcdInk = { r = 1, g = 0.7765, b = 0.451, a = 1 },
    lcdInkDim = { r = 0.6471, g = 0.4824, b = 0.2353, a = 1 },
    keyFace = { r = 0.2196, g = 0.2078, b = 0.1922, a = 1 },
    keyInk = { r = 0.9529, g = 0.8549, b = 0.698, a = 1 },
    lamp = { r = 1, g = 0.7176, b = 0.3373, a = 1 },
    ok = { r = 0.4706, g = 0.7412, b = 0.451, a = 1 },
    warn = { r = 1, g = 0.549, b = 0.2, a = 1 },
    danger = { r = 0.902, g = 0.349, b = 0.302, a = 1 },
    dangerSurface = { r = 0.149, g = 0.0235, b = 0.0235, a = 1 },
    lampBg = { r = 0.051, g = 0.051, b = 0.051, a = 1 },
   },
   green = {
    bezel = { r = 0.1176, g = 0.1373, b = 0.1294, a = 1 },
    face = { r = 0.0314, g = 0.0588, b = 0.0471, a = 1 },
    ink = { r = 0.4196, g = 0.9451, b = 0.7412, a = 1 },
    inkDim = { r = 0.2314, g = 0.4118, b = 0.3333, a = 1 },
    needle = { r = 0.9725, g = 0.3098, b = 0.1843, a = 1 },
    redline = { r = 0.902, g = 0.349, b = 0.302, a = 1 },
    lcdBg = { r = 0, g = 0.0471, b = 0.0353, a = 1 },
    lcdInk = { r = 0.4353, g = 0.9608, b = 0.898, a = 1 },
    lcdInkDim = { r = 0.1255, g = 0.5647, b = 0.5176, a = 1 },
    keyFace = { r = 0.1961, g = 0.2157, b = 0.2078, a = 1 },
    keyInk = { r = 0.7804, g = 0.9412, b = 0.8627, a = 1 },
    lamp = { r = 0.4196, g = 0.9451, b = 0.7412, a = 1 },
    ok = { r = 0.4706, g = 0.7412, b = 0.451, a = 1 },
    warn = { r = 1, g = 0.549, b = 0.2, a = 1 },
    danger = { r = 0.902, g = 0.349, b = 0.302, a = 1 },
    dangerSurface = { r = 0.149, g = 0.0235, b = 0.0235, a = 1 },
    lampBg = { r = 0.051, g = 0.051, b = 0.051, a = 1 },
   },
   white = {
    bezel = { r = 0.1333, g = 0.1333, b = 0.1333, a = 1 },
    face = { r = 0.051, g = 0.051, b = 0.051, a = 1 },
    ink = { r = 0.949, g = 0.9373, b = 0.8784, a = 1 },
    inkDim = { r = 0.4196, g = 0.4118, b = 0.3882, a = 1 },
    needle = { r = 0.9608, g = 0.1961, b = 0.1529, a = 1 },
    redline = { r = 0.902, g = 0.349, b = 0.302, a = 1 },
    lcdBg = { r = 0.6235, g = 0.6627, b = 0.5569, a = 1 },
    lcdInk = { r = 0.0941, g = 0.1098, b = 0.0706, a = 1 },
    lcdInkDim = { r = 0.2, g = 0.2118, b = 0.1804, a = 1 },
    keyFace = { r = 0.2078, g = 0.2078, b = 0.2078, a = 1 },
    keyInk = { r = 0.949, g = 0.9373, b = 0.8784, a = 1 },
    lamp = { r = 0.949, g = 0.9373, b = 0.8784, a = 1 },
    ok = { r = 0.4706, g = 0.7412, b = 0.451, a = 1 },
    warn = { r = 1, g = 0.549, b = 0.2, a = 1 },
    danger = { r = 0.902, g = 0.349, b = 0.302, a = 1 },
    dangerSurface = { r = 0.149, g = 0.0235, b = 0.0235, a = 1 },
    lampBg = { r = 0.051, g = 0.051, b = 0.051, a = 1 },
   },
   ivory = {
    bezel = { r = 0.149, g = 0.1137, b = 0.0863, a = 1 },
    face = { r = 0.9137, g = 0.8824, b = 0.7961, a = 1 },
    ink = { r = 0.1098, g = 0.102, b = 0.0824, a = 1 },
    inkDim = { r = 0.4627, g = 0.4431, b = 0.3961, a = 1 },
    needle = { r = 0.7608, g = 0.098, b = 0.098, a = 1 },
    redline = { r = 0.7608, g = 0.098, b = 0.098, a = 1 },
    lcdBg = { r = 0.6235, g = 0.6627, b = 0.5569, a = 1 },
    lcdInk = { r = 0.0941, g = 0.1098, b = 0.0706, a = 1 },
    lcdInkDim = { r = 0.2, g = 0.2118, b = 0.1804, a = 1 },
    keyFace = { r = 0.2314, g = 0.2039, b = 0.1804, a = 1 },
    keyInk = { r = 0.9412, g = 0.9059, b = 0.8235, a = 1 },
    lamp = { r = 0.9412, g = 0.9059, b = 0.8235, a = 1 },
    ok = { r = 0.4706, g = 0.7412, b = 0.451, a = 1 },
    warn = { r = 1, g = 0.549, b = 0.2, a = 1 },
    danger = { r = 0.902, g = 0.349, b = 0.302, a = 1 },
    dangerSurface = { r = 0.149, g = 0.0235, b = 0.0235, a = 1 },
    lampBg = { r = 0.051, g = 0.051, b = 0.051, a = 1 },
   },
  },
 },
 A = {
  id = "A",
  kind = "modern",
  variants = {
   full = {
    blocks = {
     {
      at = "bc",
      node = {
       k = "row",
       w = 960,
       h = 132,
       pad = 10,
       gap = 12,
       bg = "bg",
       bd = "border",
       r = 6,
       kids = {
        {
         k = "ring",
         d = 112,
         src = "rpm",
         hot = "gear",
        },
        {
         k = "col",
         grow = 1,
         gap = 8,
         kids = {
          {
           k = "row",
           h = 29,
           jc = "b",
           gap = 8,
           kids = {
            {
             k = "row",
             gap = 4,
             kids = {
              {
               k = "row",
               gap = 4,
               kids = {
                {
                 k = "ib",
                 v = "eng",
                },
                {
                 k = "ib",
                 v = "key",
                },
               },
              },
              {
               k = "row",
               gap = 4,
               ml = 8,
               kids = {
                {
                 k = "ib",
                 v = "door",
                },
                {
                 k = "ib",
                 v = "lamp",
                },
                {
                 k = "ib",
                 v = "trunk",
                },
               },
              },
              {
               k = "row",
               gap = 4,
               ml = 8,
               kids = {
                {
                 k = "ib",
                 v = "radio",
                },
                {
                 k = "ib",
                 v = "heat",
                },
               },
              },
              {
               k = "ib",
               v = "bat",
               b = 0,
               ml = 8,
              },
              {
               k = "row",
               gap = 6,
               ml = 8,
               hot = "fuel",
               when = "fuel",
               kids = {
                {
                 k = "ic",
                 v = "fside",
                 s = 10,
                },
                {
                 k = "ic",
                 v = "fuel",
                },
                {
                 k = "bar",
                 src = "fuel",
                 w = 90,
                 h = 5,
                },
                {
                 k = "t",
                 src = "fuelpct",
                 c = "auto",
                },
               },
              },
              {
               k = "row",
               gap = 4,
               ml = 8,
               hot = "cc",
               kids = {
                {
                 k = "ic",
                 v = "cc",
                },
                {
                 k = "t",
                 src = "ccv",
                 c = "auto",
                },
               },
              },
             },
            },
            {
             k = "row",
             gap = 4,
             kids = {
              {
               k = "ib",
               v = "vol",
              },
              {
               k = "slider",
               w = 64,
               h = 28,
               ml = 2,
              },
              {
               k = "ib",
               v = "theme",
               ml = 2,
              },
              {
               k = "ib",
               v = "fold",
              },
             },
            },
           },
          },
          {
           k = "row",
           h = 29,
           jc = "b",
           gap = 8,
           kids = {
            {
             k = "row",
             gap = 8,
             kids = {
              {
               k = "dot",
              },
              {
               k = "t",
               src = "status",
               c = "text",
               hot = "status",
              },
              {
               k = "btn",
               v = "detour",
               h = 28,
               px = 8,
              },
              {
               k = "t",
               src = "trip",
               c = "accent",
               shrink = 1,
              },
             },
            },
            {
             k = "row",
             gap = 12,
             kids = {
              {
               k = "row",
               h = 28,
               pad = { 0, 6 },
               gap = 4,
               bg = "bg",
               bd = "border",
               r = 6,
               hot = "cap",
               kids = {
                {
                 k = "t",
                 src = "lbl:cap",
                 c = "muted",
                },
                {
                 k = "t",
                 src = "capv",
                 c = "text",
                },
               },
              },
              {
               k = "row",
               gap = 4,
               kids = {
                {
                 k = "t",
                 src = "lbl:time",
                 c = "muted",
                },
                {
                 k = "t",
                 src = "time",
                 c = "text",
                },
               },
              },
              {
               k = "row",
               gap = 4,
               hot = "eta",
               kids = {
                {
                 k = "t",
                 src = "lbl:eta",
                 c = "muted",
                },
                {
                 k = "t",
                 src = "eta",
                 c = "text",
                },
               },
              },
             },
            },
           },
          },
          {
           k = "row",
           h = 29,
           jc = "b",
           gap = 8,
           kids = {
            {
             k = "row",
             gap = 8,
             kids = {
              {
               k = "btn",
               v = "main",
               h = 29,
               px = 10,
              },
              {
               k = "t",
               src = "lbl:gear",
               c = "muted",
              },
              {
               k = "seg",
               h = 29,
               px = 8,
              },
             },
            },
            {
             k = "row",
             gap = 4,
             kids = {
              {
               k = "ib",
               v = "zombie",
              },
              {
               k = "ib",
               v = "corpse",
              },
              {
               k = "ib",
               v = "auto",
              },
              {
               k = "ib",
               v = "animal",
              },
              {
               k = "ib",
               v = "speed",
              },
              {
               k = "row",
               h = 28,
               pad = { 0, 8 },
               gap = 4,
               ml = 4,
               bg = "bg",
               bd = "border",
               r = 10,
               hot = "chain",
               kids = {
                {
                 k = "ic",
                 v = "chain",
                },
                {
                 k = "t",
                 src = "chain",
                 c = "auto",
                },
               },
              },
              {
               k = "ib",
               v = "home",
               ml = 4,
              },
             },
            },
           },
          },
         },
        },
        {
         k = "ring",
         d = 112,
         src = "spd",
         hot = "spd",
        },
       },
      },
     },
    },
   },
   fold = {
    blocks = {
     {
      at = "bc",
      node = {
       k = "row",
       h = 132,
       pad = 10,
       gap = 12,
       bg = "bg",
       bd = "border",
       r = 6,
       kids = {
        {
         k = "ring",
         d = 112,
         src = "rpm",
         hot = "gear",
        },
        {
         k = "col",
         gap = 8,
         kids = {
          {
           k = "row",
           h = 29,
           gap = 4,
           kids = {
            {
             k = "row",
             gap = 4,
             kids = {
              {
               k = "ib",
               v = "eng",
              },
              {
               k = "ib",
               v = "key",
              },
             },
            },
            {
             k = "row",
             gap = 4,
             ml = 8,
             kids = {
              {
               k = "ib",
               v = "door",
              },
              {
               k = "ib",
               v = "lamp",
              },
              {
               k = "ib",
               v = "trunk",
              },
             },
            },
            {
             k = "row",
             gap = 4,
             ml = 8,
             kids = {
              {
               k = "ib",
               v = "radio",
              },
              {
               k = "ib",
               v = "heat",
              },
             },
            },
           },
          },
          {
           k = "row",
           h = 29,
           gap = 0,
           kids = {
            {
             k = "ib",
             v = "bat",
             b = 0,
            },
            {
             k = "row",
             gap = 6,
             ml = 8,
             hot = "fuel",
             when = "fuel",
             kids = {
              {
               k = "ic",
               v = "fside",
               s = 10,
              },
              {
               k = "ic",
               v = "fuel",
              },
              {
               k = "bar",
               src = "fuel",
               w = 70,
               h = 5,
              },
              {
               k = "t",
               src = "fuelpct",
               c = "auto",
              },
             },
            },
            {
             k = "row",
             gap = 4,
             ml = 8,
             hot = "cc",
             kids = {
              {
               k = "ic",
               v = "cc",
              },
              {
               k = "t",
               src = "ccv",
               c = "auto",
              },
             },
            },
           },
          },
          {
           k = "row",
           h = 32,
           kids = {
            {
             k = "row",
             h = 32,
             pad = { 0, 4, 0, 10 },
             gap = 8,
             bg = "surface",
             bd = "border",
             r = 10,
             kids = {
              {
               k = "dot",
              },
              {
               k = "t",
               src = "status",
               c = "text",
               hot = "status",
              },
              {
               k = "vsep",
               h = 16,
              },
              {
               k = "t",
               src = "time",
               c = "text",
              },
              {
               k = "ib",
               v = "unfold",
              },
             },
            },
           },
          },
         },
        },
        {
         k = "ring",
         d = 112,
         src = "spd",
         hot = "spd",
        },
       },
      },
     },
    },
   },
  },
 },
 B = {
  id = "B",
  kind = "modern",
  variants = {
   full = {
    blocks = {
     {
      at = "bc",
      node = {
       k = "row",
       h = 86,
       pad = 10,
       bg = "bg",
       bd = "border",
       r = 6,
       kids = {
        {
         k = "col",
         w = 205,
         h = 66,
         pad = { 0, 10, 0, 0 },
         jc = "b",
         kids = {
          {
           k = "row",
           h = 29,
           gap = 8,
           kids = {
            {
             k = "row",
             w = 28,
             h = 28,
             jc = "c",
             bd = "border",
             r = 6,
             hot = "gear",
             kids = {
              {
               k = "t",
               src = "gear",
               c = "text",
              },
             },
            },
            {
             k = "row",
             gap = 4,
             ai = "e",
             hot = "spd",
             kids = {
              {
               k = "t",
               src = "spd",
               f = "xl",
               c = "text",
               h = 40,
              },
              {
               k = "t",
               src = "unit",
               c = "muted",
              },
             },
            },
           },
          },
          {
           k = "row",
           h = 29,
           gap = 6,
           kids = {
            {
             k = "bar",
             src = "rpm",
             w = 96,
             h = 5,
            },
            {
             k = "t",
             src = "rpmt",
             c = "muted",
            },
           },
          },
         },
        },
        {
         k = "vsep",
         h = 66,
        },
        {
         k = "col",
         grow = 1,
         h = 66,
         pad = { 0, 10 },
         jc = "b",
         kids = {
          {
           k = "row",
           h = 29,
           jc = "b",
           gap = 8,
           kids = {
            {
             k = "row",
             gap = 8,
             kids = {
              {
               k = "dot",
              },
              {
               k = "t",
               src = "status",
               c = "text",
               hot = "status",
              },
              {
               k = "t",
               src = "trip",
               c = "accent",
               shrink = 1,
              },
             },
            },
            {
             k = "row",
             gap = 8,
             kids = {
              {
               k = "btn",
               v = "detour",
               h = 29,
               px = 8,
              },
              {
               k = "btn",
               v = "main",
               h = 29,
               px = 8,
              },
             },
            },
           },
          },
          {
           k = "row",
           h = 29,
           jc = "b",
           gap = 16,
           kids = {
            {
             k = "row",
             gap = 10,
             kids = {
              {
               k = "row",
               h = 28,
               pad = { 0, 6 },
               gap = 4,
               bg = "bg",
               bd = "border",
               r = 6,
               hot = "cap",
               kids = {
                {
                 k = "t",
                 src = "lbl:cap",
                 c = "muted",
                },
                {
                 k = "t",
                 src = "capv",
                 c = "text",
                },
               },
              },
              {
               k = "row",
               gap = 4,
               kids = {
                {
                 k = "t",
                 src = "lbl:time",
                 c = "muted",
                },
                {
                 k = "t",
                 src = "time",
                 c = "text",
                },
               },
              },
              {
               k = "row",
               gap = 4,
               hot = "eta",
               kids = {
                {
                 k = "t",
                 src = "lbl:eta",
                 c = "muted",
                },
                {
                 k = "t",
                 src = "eta",
                 c = "text",
                },
               },
              },
             },
            },
            {
             k = "row",
             gap = 6,
             kids = {
              {
               k = "t",
               src = "lbl:gear",
               c = "muted",
              },
              {
               k = "seg",
               h = 28,
               px = 7,
              },
             },
            },
           },
          },
         },
        },
        {
         k = "vsep",
         h = 66,
        },
        {
         k = "col",
         h = 66,
         pad = { 0, 0, 0, 10 },
         jc = "b",
         kids = {
          {
           k = "row",
           h = 29,
           jc = "b",
           gap = 12,
           kids = {
            {
             k = "row",
             gap = 12,
             kids = {
              {
               k = "row",
               gap = 4,
               kids = {
                {
                 k = "ib",
                 v = "eng",
                },
                {
                 k = "ib",
                 v = "key",
                },
               },
              },
              {
               k = "row",
               gap = 4,
               kids = {
                {
                 k = "ib",
                 v = "door",
                },
                {
                 k = "ib",
                 v = "lamp",
                },
                {
                 k = "ib",
                 v = "trunk",
                },
               },
              },
              {
               k = "row",
               gap = 4,
               kids = {
                {
                 k = "ib",
                 v = "radio",
                },
                {
                 k = "ib",
                 v = "heat",
                },
               },
              },
              {
               k = "ib",
               v = "bat",
               b = 0,
              },
             },
            },
            {
             k = "row",
             gap = 4,
             hot = "fuel",
             when = "fuel",
             kids = {
              {
               k = "ic",
               v = "fside",
               s = 10,
              },
              {
               k = "ic",
               v = "fuel",
              },
              {
               k = "bar",
               src = "fuel",
               w = 56,
               h = 5,
              },
              {
               k = "t",
               src = "fuelpct",
               c = "auto",
              },
             },
            },
           },
          },
          {
           k = "row",
           h = 29,
           jc = "b",
           gap = 4,
           kids = {
            {
             k = "row",
             h = 28,
             gap = 2,
             hot = "cc",
             kids = {
              {
               k = "ic",
               v = "cc",
              },
              {
               k = "t",
               src = "ccv",
               c = "auto",
              },
             },
            },
            {
             k = "row",
             gap = 4,
             kids = {
              {
               k = "ib",
               v = "zombie",
              },
              {
               k = "ib",
               v = "corpse",
              },
              {
               k = "ib",
               v = "auto",
              },
              {
               k = "ib",
               v = "animal",
              },
              {
               k = "ib",
               v = "speed",
              },
             },
            },
            {
             k = "row",
             h = 28,
             pad = { 0, 6 },
             gap = 2,
             bd = "border",
             r = 6,
             hot = "chain",
             kids = {
              {
               k = "ic",
               v = "chain",
              },
              {
               k = "t",
               src = "chain",
               c = "auto",
              },
             },
            },
            {
             k = "ib",
             v = "home",
            },
            {
             k = "ib",
             v = "vol",
            },
            {
             k = "slider",
             w = 52,
             h = 28,
            },
            {
             k = "ib",
             v = "theme",
            },
            {
             k = "ib",
             v = "fold",
            },
           },
          },
         },
        },
       },
      },
     },
    },
   },
   fold = {
    blocks = {
     {
      at = "bc",
      node = {
       k = "row",
       h = 86,
       pad = 10,
       bg = "bg",
       bd = "border",
       r = 6,
       kids = {
        {
         k = "col",
         w = 205,
         h = 66,
         pad = { 0, 10, 0, 0 },
         jc = "b",
         kids = {
          {
           k = "row",
           h = 29,
           gap = 8,
           kids = {
            {
             k = "row",
             w = 28,
             h = 28,
             jc = "c",
             bd = "border",
             r = 6,
             hot = "gear",
             kids = {
              {
               k = "t",
               src = "gear",
               c = "text",
              },
             },
            },
            {
             k = "row",
             gap = 4,
             ai = "e",
             hot = "spd",
             kids = {
              {
               k = "t",
               src = "spd",
               f = "xl",
               c = "text",
               h = 40,
              },
              {
               k = "t",
               src = "unit",
               c = "muted",
              },
             },
            },
           },
          },
          {
           k = "row",
           h = 29,
           gap = 6,
           kids = {
            {
             k = "bar",
             src = "rpm",
             w = 96,
             h = 5,
            },
            {
             k = "t",
             src = "rpmt",
             c = "muted",
            },
           },
          },
         },
        },
        {
         k = "vsep",
         h = 66,
        },
        {
         k = "col",
         h = 66,
         pad = { 0, 0, 0, 10 },
         jc = "b",
         kids = {
          {
           k = "row",
           h = 29,
           jc = "b",
           gap = 16,
           kids = {
            {
             k = "row",
             gap = 12,
             kids = {
              {
               k = "row",
               gap = 4,
               kids = {
                {
                 k = "ib",
                 v = "eng",
                },
                {
                 k = "ib",
                 v = "key",
                },
               },
              },
              {
               k = "row",
               gap = 4,
               kids = {
                {
                 k = "ib",
                 v = "door",
                },
                {
                 k = "ib",
                 v = "lamp",
                },
                {
                 k = "ib",
                 v = "trunk",
                },
               },
              },
              {
               k = "row",
               gap = 4,
               kids = {
                {
                 k = "ib",
                 v = "radio",
                },
                {
                 k = "ib",
                 v = "heat",
                },
               },
              },
              {
               k = "ib",
               v = "bat",
               b = 0,
              },
             },
            },
            {
             k = "row",
             gap = 4,
             hot = "fuel",
             when = "fuel",
             kids = {
              {
               k = "ic",
               v = "fside",
               s = 10,
              },
              {
               k = "ic",
               v = "fuel",
              },
              {
               k = "bar",
               src = "fuel",
               w = 56,
               h = 5,
              },
              {
               k = "t",
               src = "fuelpct",
               c = "auto",
              },
             },
            },
           },
          },
          {
           k = "row",
           h = 29,
           jc = "b",
           gap = 16,
           kids = {
            {
             k = "row",
             h = 28,
             gap = 2,
             hot = "cc",
             kids = {
              {
               k = "ic",
               v = "cc",
              },
              {
               k = "t",
               src = "ccv",
               c = "auto",
              },
             },
            },
            {
             k = "row",
             h = 30,
             pad = { 0, 0, 0, 10 },
             bd = "border",
             r = 6,
             kids = {
              {
               k = "dot",
              },
              {
               k = "t",
               src = "status",
               c = "text",
               hot = "status",
               ml = 8,
              },
              {
               k = "t",
               src = "time",
               c = "text",
               ml = 12,
              },
              {
               k = "vsep",
               h = 28,
               ml = 10,
              },
              {
               k = "ib",
               v = "unfold",
               b = 0,
              },
             },
            },
           },
          },
         },
        },
       },
      },
     },
    },
   },
   narrow = {
    blocks = {
     {
      at = "bc",
      node = {
       k = "row",
       h = 124,
       pad = 10,
       bg = "bg",
       bd = "border",
       r = 6,
       kids = {
        {
         k = "col",
         w = 205,
         h = 102,
         pad = { 0, 10, 0, 0 },
         jc = "b",
         kids = {
          {
           k = "row",
           h = 29,
           gap = 8,
           kids = {
            {
             k = "row",
             w = 28,
             h = 28,
             jc = "c",
             bd = "border",
             r = 6,
             hot = "gear",
             kids = {
              {
               k = "t",
               src = "gear",
               c = "text",
              },
             },
            },
            {
             k = "row",
             gap = 4,
             ai = "e",
             hot = "spd",
             kids = {
              {
               k = "t",
               src = "spd",
               f = "xl",
               c = "text",
               h = 40,
              },
              {
               k = "t",
               src = "unit",
               c = "muted",
              },
             },
            },
           },
          },
          {
           k = "row",
           h = 29,
           gap = 6,
           kids = {
            {
             k = "bar",
             src = "rpm",
             w = 96,
             h = 5,
            },
            {
             k = "t",
             src = "rpmt",
             c = "muted",
            },
           },
          },
          {
           k = "row",
           h = 29,
           gap = 10,
           kids = {
            {
             k = "row",
             gap = 4,
             hot = "fuel",
             when = "fuel",
             kids = {
              {
               k = "ic",
               v = "fside",
               s = 10,
              },
              {
               k = "ic",
               v = "fuel",
              },
              {
               k = "bar",
               src = "fuel",
               w = 56,
               h = 5,
              },
              {
               k = "t",
               src = "fuelpct",
               c = "auto",
              },
             },
            },
            {
             k = "row",
             h = 28,
             gap = 2,
             hot = "cc",
             kids = {
              {
               k = "ic",
               v = "cc",
              },
              {
               k = "t",
               src = "ccv",
               c = "auto",
              },
             },
            },
           },
          },
         },
        },
        {
         k = "vsep",
         h = 102,
        },
        {
         k = "col",
         grow = 1,
         h = 102,
         pad = { 0, 10 },
         jc = "b",
         kids = {
          {
           k = "row",
           h = 29,
           jc = "b",
           gap = 8,
           kids = {
            {
             k = "row",
             gap = 8,
             kids = {
              {
               k = "dot",
              },
              {
               k = "t",
               src = "status",
               c = "text",
               hot = "status",
              },
              {
               k = "t",
               src = "trip",
               c = "accent",
               shrink = 1,
              },
             },
            },
            {
             k = "row",
             gap = 8,
             kids = {
              {
               k = "btn",
               v = "detour",
               h = 29,
               px = 8,
              },
              {
               k = "btn",
               v = "main",
               h = 29,
               px = 8,
              },
             },
            },
           },
          },
          {
           k = "row",
           h = 29,
           jc = "b",
           gap = 16,
           kids = {
            {
             k = "row",
             gap = 10,
             kids = {
              {
               k = "row",
               h = 28,
               pad = { 0, 6 },
               gap = 4,
               bg = "bg",
               bd = "border",
               r = 6,
               hot = "cap",
               kids = {
                {
                 k = "t",
                 src = "lbl:cap",
                 c = "muted",
                },
                {
                 k = "t",
                 src = "capv",
                 c = "text",
                },
               },
              },
              {
               k = "row",
               gap = 4,
               kids = {
                {
                 k = "t",
                 src = "lbl:time",
                 c = "muted",
                },
                {
                 k = "t",
                 src = "time",
                 c = "text",
                },
               },
              },
              {
               k = "row",
               gap = 4,
               hot = "eta",
               kids = {
                {
                 k = "t",
                 src = "lbl:eta",
                 c = "muted",
                },
                {
                 k = "t",
                 src = "eta",
                 c = "text",
                },
               },
              },
             },
            },
            {
             k = "row",
             gap = 6,
             kids = {
              {
               k = "t",
               src = "lbl:gear",
               c = "muted",
              },
              {
               k = "seg",
               h = 28,
               px = 7,
              },
             },
            },
           },
          },
          {
           k = "row",
           h = 29,
           jc = "b",
           gap = 10,
           kids = {
            {
             k = "row",
             gap = 10,
             kids = {
              {
               k = "row",
               gap = 4,
               kids = {
                {
                 k = "ib",
                 v = "zombie",
                },
                {
                 k = "ib",
                 v = "corpse",
                },
                {
                 k = "ib",
                 v = "auto",
                },
                {
                 k = "ib",
                 v = "animal",
                },
                {
                 k = "ib",
                 v = "speed",
                },
               },
              },
              {
               k = "row",
               h = 28,
               pad = { 0, 6 },
               gap = 2,
               bd = "border",
               r = 6,
               hot = "chain",
               kids = {
                {
                 k = "ic",
                 v = "chain",
                },
                {
                 k = "t",
                 src = "chain",
                 c = "auto",
                },
               },
              },
              {
               k = "ib",
               v = "home",
              },
              {
               k = "row",
               gap = 6,
               kids = {
                {
                 k = "ib",
                 v = "vol",
                },
                {
                 k = "slider",
                 w = 52,
                 h = 28,
                },
               },
              },
             },
            },
            {
             k = "row",
             gap = 4,
             kids = {
              {
               k = "ib",
               v = "theme",
              },
              {
               k = "ib",
               v = "fold",
              },
             },
            },
           },
          },
         },
        },
        {
         k = "vsep",
         h = 102,
        },
        {
         k = "col",
         h = 102,
         pad = { 0, 0, 0, 10 },
         jc = "b",
         kids = {
          {
           k = "row",
           h = 29,
           gap = 4,
           kids = {
            {
             k = "ib",
             v = "eng",
            },
            {
             k = "ib",
             v = "key",
            },
            {
             k = "ib",
             v = "bat",
             b = 0,
            },
           },
          },
          {
           k = "row",
           h = 29,
           gap = 4,
           kids = {
            {
             k = "ib",
             v = "door",
            },
            {
             k = "ib",
             v = "lamp",
            },
            {
             k = "ib",
             v = "trunk",
            },
           },
          },
          {
           k = "row",
           h = 29,
           gap = 4,
           kids = {
            {
             k = "ib",
             v = "radio",
            },
            {
             k = "ib",
             v = "heat",
            },
           },
          },
         },
        },
       },
      },
     },
    },
   },
  },
 },
 C = {
  id = "C",
  kind = "modern",
  variants = {
   full = {
    blocks = {
     {
      at = "bc",
      node = {
       k = "row",
       h = 136,
       gap = 8,
       ai = "x",
       kids = {
        {
         k = "col",
         w = 250,
         pad = 8,
         jc = "b",
         bg = "bg",
         bd = "border",
         r = 6,
         kids = {
          {
           k = "t",
           src = "lbl:veh",
           c = "muted",
          },
          {
           k = "col",
           gap = 4,
           kids = {
            {
             k = "row",
             gap = 12,
             kids = {
              {
               k = "row",
               gap = 4,
               kids = {
                {
                 k = "ib",
                 v = "eng",
                },
                {
                 k = "ib",
                 v = "key",
                },
               },
              },
              {
               k = "row",
               gap = 4,
               kids = {
                {
                 k = "ib",
                 v = "door",
                },
                {
                 k = "ib",
                 v = "lamp",
                },
                {
                 k = "ib",
                 v = "trunk",
                },
               },
              },
             },
            },
            {
             k = "row",
             gap = 12,
             kids = {
              {
               k = "row",
               gap = 4,
               kids = {
                {
                 k = "ib",
                 v = "radio",
                },
                {
                 k = "ib",
                 v = "heat",
                },
               },
              },
              {
               k = "ib",
               v = "bat",
               b = 0,
              },
             },
            },
           },
          },
          {
           k = "row",
           gap = 6,
           hot = "fuel",
           when = "fuel",
           kids = {
            {
             k = "ic",
             v = "fside",
             s = 10,
            },
            {
             k = "ic",
             v = "fuel",
            },
            {
             k = "bar",
             src = "fuel",
             w = 40,
             h = 5,
             grow = 1,
            },
            {
             k = "t",
             src = "fuelpct",
             c = "auto",
            },
           },
          },
         },
        },
        {
         k = "col",
         w = 210,
         pad = 8,
         jc = "b",
         bg = "bg",
         bd = "border",
         r = 6,
         kids = {
          {
           k = "row",
           jc = "b",
           kids = {
            {
             k = "t",
             src = "lbl:drive",
             c = "muted",
            },
            {
             k = "row",
             h = 28,
             gap = 4,
             hot = "cc",
             kids = {
              {
               k = "ic",
               v = "cc",
              },
              {
               k = "t",
               src = "ccv",
               c = "auto",
              },
             },
            },
           },
          },
          {
           k = "row",
           jc = "b",
           ai = "e",
           kids = {
            {
             k = "row",
             gap = 4,
             ai = "e",
             hot = "spd",
             kids = {
              {
               k = "t",
               src = "spd",
               f = "xl",
               c = "text",
               h = 40,
              },
              {
               k = "t",
               src = "unit",
               c = "muted",
              },
             },
            },
            {
             k = "row",
             w = 28,
             h = 28,
             jc = "c",
             bg = "bg",
             bd = "border",
             r = 6,
             hot = "gear",
             kids = {
              {
               k = "t",
               src = "gear",
               c = "text",
              },
             },
            },
           },
          },
          {
           k = "row",
           gap = 6,
           kids = {
            {
             k = "bar",
             src = "rpm",
             w = 40,
             h = 5,
             grow = 1,
            },
            {
             k = "t",
             src = "rpmt",
             c = "muted",
            },
           },
          },
         },
        },
        {
         k = "col",
         grow = 1,
         pad = 8,
         jc = "b",
         bg = "bg",
         bd = "border",
         r = 6,
         kids = {
          {
           k = "row",
           jc = "b",
           gap = 6,
           kids = {
            {
             k = "row",
             gap = 8,
             kids = {
              {
               k = "dot",
              },
              {
               k = "t",
               src = "status",
               c = "text",
               hot = "status",
              },
              {
               k = "t",
               src = "trip",
               c = "accent",
               shrink = 1,
              },
             },
            },
            {
             k = "row",
             gap = 4,
             kids = {
              {
               k = "ib",
               v = "vol",
              },
              {
               k = "slider",
               w = 56,
               h = 28,
              },
              {
               k = "ib",
               v = "theme",
              },
              {
               k = "ib",
               v = "fold",
              },
             },
            },
           },
          },
          {
           k = "row",
           jc = "b",
           gap = 8,
           kids = {
            {
             k = "row",
             gap = 12,
             kids = {
              {
               k = "row",
               h = 28,
               pad = { 0, 6 },
               gap = 4,
               bg = "bg",
               bd = "border",
               r = 6,
               hot = "cap",
               kids = {
                {
                 k = "t",
                 src = "lbl:cap",
                 c = "muted",
                },
                {
                 k = "t",
                 src = "capv",
                 c = "text",
                },
               },
              },
              {
               k = "row",
               gap = 4,
               kids = {
                {
                 k = "t",
                 src = "lbl:time",
                 c = "muted",
                },
                {
                 k = "t",
                 src = "time",
                 c = "text",
                },
               },
              },
              {
               k = "row",
               gap = 4,
               hot = "eta",
               kids = {
                {
                 k = "t",
                 src = "lbl:eta",
                 c = "muted",
                },
                {
                 k = "t",
                 src = "eta",
                 c = "text",
                },
               },
              },
             },
            },
            {
             k = "row",
             gap = 6,
             kids = {
              {
               k = "btn",
               v = "detour",
               h = 28,
               px = 8,
              },
              {
               k = "btn",
               v = "main",
               h = 28,
               px = 8,
              },
             },
            },
           },
          },
          {
           k = "row",
           jc = "b",
           gap = 6,
           kids = {
            {
             k = "row",
             gap = 4,
             kids = {
              {
               k = "t",
               src = "lbl:gear",
               c = "muted",
              },
              {
               k = "seg",
               h = 28,
               px = 6,
               ml = 2,
              },
             },
            },
            {
             k = "row",
             gap = 4,
             kids = {
              {
               k = "ib",
               v = "zombie",
              },
              {
               k = "ib",
               v = "corpse",
              },
              {
               k = "ib",
               v = "auto",
              },
              {
               k = "ib",
               v = "animal",
              },
              {
               k = "ib",
               v = "speed",
              },
             },
            },
            {
             k = "row",
             gap = 4,
             kids = {
              {
               k = "row",
               h = 28,
               pad = { 0, 8 },
               gap = 4,
               bg = "bg",
               bd = "border",
               r = 6,
               hot = "chain",
               kids = {
                {
                 k = "ic",
                 v = "chain",
                },
                {
                 k = "t",
                 src = "chain",
                 c = "auto",
                },
               },
              },
              {
               k = "ib",
               v = "home",
              },
             },
            },
           },
          },
         },
        },
       },
      },
     },
    },
   },
   fold = {
    blocks = {
     {
      at = "bc",
      node = {
       k = "row",
       h = 136,
       gap = 8,
       ai = "e",
       kids = {
        {
         k = "col",
         w = 250,
         h = 136,
         pad = 8,
         jc = "b",
         bg = "bg",
         bd = "border",
         r = 6,
         kids = {
          {
           k = "t",
           src = "lbl:veh",
           c = "muted",
          },
          {
           k = "col",
           gap = 4,
           kids = {
            {
             k = "row",
             gap = 12,
             kids = {
              {
               k = "row",
               gap = 4,
               kids = {
                {
                 k = "ib",
                 v = "eng",
                },
                {
                 k = "ib",
                 v = "key",
                },
               },
              },
              {
               k = "row",
               gap = 4,
               kids = {
                {
                 k = "ib",
                 v = "door",
                },
                {
                 k = "ib",
                 v = "lamp",
                },
                {
                 k = "ib",
                 v = "trunk",
                },
               },
              },
             },
            },
            {
             k = "row",
             gap = 12,
             kids = {
              {
               k = "row",
               gap = 4,
               kids = {
                {
                 k = "ib",
                 v = "radio",
                },
                {
                 k = "ib",
                 v = "heat",
                },
               },
              },
              {
               k = "ib",
               v = "bat",
               b = 0,
              },
             },
            },
           },
          },
          {
           k = "row",
           gap = 6,
           hot = "fuel",
           when = "fuel",
           kids = {
            {
             k = "ic",
             v = "fside",
             s = 10,
            },
            {
             k = "ic",
             v = "fuel",
            },
            {
             k = "bar",
             src = "fuel",
             w = 40,
             h = 5,
             grow = 1,
            },
            {
             k = "t",
             src = "fuelpct",
             c = "auto",
            },
           },
          },
         },
        },
        {
         k = "col",
         w = 210,
         h = 136,
         pad = 8,
         jc = "b",
         bg = "bg",
         bd = "border",
         r = 6,
         kids = {
          {
           k = "row",
           jc = "b",
           kids = {
            {
             k = "t",
             src = "lbl:drive",
             c = "muted",
            },
            {
             k = "row",
             h = 28,
             gap = 4,
             hot = "cc",
             kids = {
              {
               k = "ic",
               v = "cc",
              },
              {
               k = "t",
               src = "ccv",
               c = "auto",
              },
             },
            },
           },
          },
          {
           k = "row",
           jc = "b",
           ai = "e",
           kids = {
            {
             k = "row",
             gap = 4,
             ai = "e",
             hot = "spd",
             kids = {
              {
               k = "t",
               src = "spd",
               f = "xl",
               c = "text",
               h = 40,
              },
              {
               k = "t",
               src = "unit",
               c = "muted",
              },
             },
            },
            {
             k = "row",
             w = 28,
             h = 28,
             jc = "c",
             bg = "bg",
             bd = "border",
             r = 6,
             hot = "gear",
             kids = {
              {
               k = "t",
               src = "gear",
               c = "text",
              },
             },
            },
           },
          },
          {
           k = "row",
           gap = 6,
           kids = {
            {
             k = "bar",
             src = "rpm",
             w = 40,
             h = 5,
             grow = 1,
            },
            {
             k = "t",
             src = "rpmt",
             c = "muted",
            },
           },
          },
         },
        },
        {
         k = "row",
         h = 44,
         pad = { 0, 8, 0, 16 },
         gap = 8,
         bg = "bg",
         bd = "border",
         r = 20,
         kids = {
          {
           k = "dot",
          },
          {
           k = "t",
           src = "status",
           c = "text",
           hot = "status",
          },
          {
           k = "vsep",
           h = 16,
          },
          {
           k = "t",
           src = "time",
           c = "text",
          },
          {
           k = "ib",
           v = "unfold",
          },
         },
        },
       },
      },
     },
    },
   },
  },
 },
 D = {
  id = "D",
  kind = "modern",
  variants = {
   full = {
    blocks = {
     {
      at = "bl",
      node = {
       k = "row",
       w = 400,
       h = 120,
       pad = 10,
       gap = 16,
       ai = "x",
       bg = "bg",
       bd = "border",
       r = 6,
       kids = {
        {
         k = "col",
         w = 152,
         jc = "b",
         kids = {
          {
           k = "row",
           jc = "b",
           ai = "s",
           kids = {
            {
             k = "row",
             gap = 4,
             ai = "e",
             hot = "spd",
             kids = {
              {
               k = "t",
               src = "spd",
               f = "xl",
               c = "text",
               h = 40,
              },
              {
               k = "t",
               src = "unit",
               c = "muted",
              },
             },
            },
            {
             k = "row",
             w = 28,
             h = 28,
             jc = "c",
             bg = "bg",
             bd = "border",
             r = 6,
             hot = "gear",
             kids = {
              {
               k = "t",
               src = "gear",
               c = "text",
              },
             },
            },
           },
          },
          {
           k = "col",
           gap = 3,
           kids = {
            {
             k = "bar",
             src = "rpm",
             w = 152,
             h = 6,
            },
            {
             k = "t",
             src = "rpmt",
             c = "muted",
            },
           },
          },
          {
           k = "row",
           kids = {
            {
             k = "row",
             gap = 6,
             hot = "cc",
             kids = {
              {
               k = "ic",
               v = "cc",
              },
              {
               k = "t",
               src = "ccv",
               c = "auto",
              },
             },
            },
           },
          },
         },
        },
        {
         k = "col",
         w = 212,
         jc = "b",
         kids = {
          {
           k = "row",
           h = 28,
           kids = {
            {
             k = "row",
             gap = 4,
             kids = {
              {
               k = "ib",
               v = "eng",
              },
              {
               k = "ib",
               v = "key",
              },
             },
            },
            {
             k = "row",
             gap = 4,
             ml = 12,
             kids = {
              {
               k = "ib",
               v = "door",
              },
              {
               k = "ib",
               v = "lamp",
              },
              {
               k = "ib",
               v = "trunk",
              },
             },
            },
           },
          },
          {
           k = "row",
           h = 28,
           kids = {
            {
             k = "row",
             gap = 4,
             kids = {
              {
               k = "ib",
               v = "radio",
              },
              {
               k = "ib",
               v = "heat",
              },
             },
            },
            {
             k = "ib",
             v = "bat",
             b = 0,
             ml = 12,
            },
           },
          },
          {
           k = "row",
           h = 24,
           gap = 6,
           hot = "fuel",
           when = "fuel",
           kids = {
            {
             k = "ic",
             v = "fside",
             s = 10,
            },
            {
             k = "ic",
             v = "fuel",
            },
            {
             k = "bar",
             src = "fuel",
             w = 40,
             h = 6,
             grow = 1,
            },
            {
             k = "t",
             src = "fuelpct",
             c = "auto",
            },
           },
          },
         },
        },
       },
      },
     },
     {
      at = "br",
      node = {
       k = "col",
       h = 120,
       pad = 10,
       jc = "b",
       bg = "bg",
       bd = "border",
       r = 6,
       kids = {
        {
         k = "row",
         h = 29,
         jc = "b",
         gap = 8,
         kids = {
          {
           k = "row",
           gap = 8,
           kids = {
            {
             k = "dot",
            },
            {
             k = "t",
             src = "status",
             c = "text",
             hot = "status",
            },
            {
             k = "t",
             src = "trip",
             c = "accent",
             shrink = 1,
            },
           },
          },
          {
           k = "row",
           gap = 6,
           kids = {
            {
             k = "btn",
             v = "detour",
             h = 29,
             px = 10,
            },
            {
             k = "btn",
             v = "main",
             h = 29,
             px = 10,
            },
           },
          },
         },
        },
        {
         k = "row",
         h = 29,
         jc = "b",
         gap = 8,
         kids = {
          {
           k = "row",
           kids = {
            {
             k = "row",
             h = 29,
             pad = { 0, 8 },
             gap = 6,
             bg = "bg",
             bd = "border",
             r = 6,
             hot = "cap",
             kids = {
              {
               k = "t",
               src = "lbl:cap",
               c = "muted",
              },
              {
               k = "t",
               src = "capv",
               c = "accent",
              },
             },
            },
            {
             k = "row",
             gap = 6,
             ml = 12,
             kids = {
              {
               k = "t",
               src = "lbl:time",
               c = "muted",
              },
              {
               k = "t",
               src = "time",
               c = "text",
              },
             },
            },
            {
             k = "row",
             gap = 6,
             ml = 12,
             hot = "eta",
             kids = {
              {
               k = "t",
               src = "lbl:eta",
               c = "muted",
              },
              {
               k = "t",
               src = "eta",
               c = "text",
              },
             },
            },
           },
          },
          {
           k = "row",
           gap = 8,
           kids = {
            {
             k = "t",
             src = "lbl:gear",
             c = "muted",
            },
            {
             k = "seg",
             h = 29,
             px = 8,
            },
           },
          },
         },
        },
        {
         k = "row",
         h = 29,
         jc = "b",
         gap = 8,
         kids = {
          {
           k = "row",
           gap = 16,
           kids = {
            {
             k = "row",
             gap = 4,
             kids = {
              {
               k = "ib",
               v = "zombie",
              },
              {
               k = "ib",
               v = "corpse",
              },
              {
               k = "ib",
               v = "auto",
              },
              {
               k = "ib",
               v = "animal",
              },
              {
               k = "ib",
               v = "speed",
              },
             },
            },
            {
             k = "row",
             gap = 4,
             kids = {
              {
               k = "row",
               h = 28,
               pad = { 0, 10 },
               gap = 4,
               bg = "bg",
               bd = "border",
               r = 10,
               hot = "chain",
               kids = {
                {
                 k = "ic",
                 v = "chain",
                },
                {
                 k = "t",
                 src = "chain",
                 c = "auto",
                },
               },
              },
              {
               k = "ib",
               v = "home",
              },
             },
            },
           },
          },
          {
           k = "row",
           gap = 6,
           kids = {
            {
             k = "ib",
             v = "vol",
            },
            {
             k = "slider",
             w = 64,
             h = 28,
            },
            {
             k = "ib",
             v = "theme",
            },
            {
             k = "ib",
             v = "fold",
            },
           },
          },
         },
        },
       },
      },
     },
    },
   },
   fold = {
    blocks = {
     {
      at = "bl",
      node = {
       k = "row",
       w = 400,
       h = 120,
       pad = 10,
       gap = 16,
       ai = "x",
       bg = "bg",
       bd = "border",
       r = 6,
       kids = {
        {
         k = "col",
         w = 152,
         jc = "b",
         kids = {
          {
           k = "row",
           jc = "b",
           ai = "s",
           kids = {
            {
             k = "row",
             gap = 4,
             ai = "e",
             hot = "spd",
             kids = {
              {
               k = "t",
               src = "spd",
               f = "xl",
               c = "text",
               h = 40,
              },
              {
               k = "t",
               src = "unit",
               c = "muted",
              },
             },
            },
            {
             k = "row",
             w = 28,
             h = 28,
             jc = "c",
             bg = "bg",
             bd = "border",
             r = 6,
             hot = "gear",
             kids = {
              {
               k = "t",
               src = "gear",
               c = "text",
              },
             },
            },
           },
          },
          {
           k = "col",
           gap = 3,
           kids = {
            {
             k = "bar",
             src = "rpm",
             w = 152,
             h = 6,
            },
            {
             k = "t",
             src = "rpmt",
             c = "muted",
            },
           },
          },
          {
           k = "row",
           kids = {
            {
             k = "row",
             gap = 6,
             hot = "cc",
             kids = {
              {
               k = "ic",
               v = "cc",
              },
              {
               k = "t",
               src = "ccv",
               c = "auto",
              },
             },
            },
           },
          },
         },
        },
        {
         k = "col",
         w = 212,
         jc = "b",
         kids = {
          {
           k = "row",
           h = 28,
           kids = {
            {
             k = "row",
             gap = 4,
             kids = {
              {
               k = "ib",
               v = "eng",
              },
              {
               k = "ib",
               v = "key",
              },
             },
            },
            {
             k = "row",
             gap = 4,
             ml = 12,
             kids = {
              {
               k = "ib",
               v = "door",
              },
              {
               k = "ib",
               v = "lamp",
              },
              {
               k = "ib",
               v = "trunk",
              },
             },
            },
           },
          },
          {
           k = "row",
           h = 28,
           kids = {
            {
             k = "row",
             gap = 4,
             kids = {
              {
               k = "ib",
               v = "radio",
              },
              {
               k = "ib",
               v = "heat",
              },
             },
            },
            {
             k = "ib",
             v = "bat",
             b = 0,
             ml = 12,
            },
           },
          },
          {
           k = "row",
           h = 24,
           gap = 6,
           hot = "fuel",
           when = "fuel",
           kids = {
            {
             k = "ic",
             v = "fside",
             s = 10,
            },
            {
             k = "ic",
             v = "fuel",
            },
            {
             k = "bar",
             src = "fuel",
             w = 40,
             h = 6,
             grow = 1,
            },
            {
             k = "t",
             src = "fuelpct",
             c = "auto",
            },
           },
          },
         },
        },
       },
      },
     },
     {
      at = "br",
      node = {
       k = "row",
       h = 44,
       pad = { 0, 10 },
       gap = 10,
       bg = "bg",
       bd = "border",
       r = 10,
       kids = {
        {
         k = "row",
         gap = 8,
         kids = {
          {
           k = "dot",
          },
          {
           k = "t",
           src = "status",
           c = "text",
           hot = "status",
          },
         },
        },
        {
         k = "vsep",
         h = 16,
        },
        {
         k = "t",
         src = "time",
         c = "text",
        },
        {
         k = "ib",
         v = "unfold",
        },
       },
      },
     },
    },
   },
  },
 },
 E = {
  id = "E",
  kind = "modern",
  variants = {
   full = {
    blocks = {
     {
      at = "bc",
      node = {
       k = "col",
       h = 136,
       gap = 6,
       kids = {
        {
         k = "row",
         h = 48,
         pad = 10,
         gap = 16,
         jc = "b",
         bg = "bg",
         bd = "border",
         r = 6,
         when = "drawer",
         kids = {
          {
           k = "row",
           gap = 24,
           kids = {
            {
             k = "row",
             gap = 8,
             kids = {
              {
               k = "t",
               src = "lbl:veh",
               c = "muted",
              },
              {
               k = "ib",
               v = "bat",
               b = 0,
              },
              {
               k = "row",
               gap = 4,
               kids = {
                {
                 k = "ib",
                 v = "door",
                },
                {
                 k = "ib",
                 v = "lamp",
                },
                {
                 k = "ib",
                 v = "trunk",
                },
                {
                 k = "ib",
                 v = "radio",
                },
                {
                 k = "ib",
                 v = "heat",
                },
               },
              },
              {
               k = "row",
               h = 28,
               gap = 4,
               hot = "cc",
               kids = {
                {
                 k = "ic",
                 v = "cc",
                },
                {
                 k = "t",
                 src = "ccv",
                 c = "auto",
                },
               },
              },
             },
            },
            {
             k = "row",
             gap = 8,
             kids = {
              {
               k = "t",
               src = "lbl:policy",
               c = "muted",
              },
              {
               k = "row",
               gap = 4,
               kids = {
                {
                 k = "ib",
                 v = "zombie",
                },
                {
                 k = "ib",
                 v = "corpse",
                },
                {
                 k = "ib",
                 v = "auto",
                },
                {
                 k = "ib",
                 v = "animal",
                },
                {
                 k = "ib",
                 v = "speed",
                },
               },
              },
              {
               k = "row",
               h = 28,
               pad = { 0, 10 },
               gap = 4,
               bg = "bg",
               bd = "border",
               r = 10,
               hot = "chain",
               kids = {
                {
                 k = "ic",
                 v = "chain",
                },
                {
                 k = "t",
                 src = "chain",
                 c = "auto",
                },
               },
              },
              {
               k = "ib",
               v = "home",
              },
             },
            },
           },
          },
          {
           k = "row",
           gap = 6,
           kids = {
            {
             k = "ib",
             v = "vol",
            },
            {
             k = "slider",
             w = 64,
             h = 28,
            },
            {
             k = "ib",
             v = "theme",
            },
           },
          },
         },
        },
        {
         k = "row",
         h = 82,
         pad = { 8, 10 },
         gap = 14,
         ai = "x",
         bg = "bg",
         bd = "border",
         r = 6,
         kids = {
          {
           k = "row",
           gap = 8,
           ai = "x",
           kids = {
            {
             k = "col",
             jc = "b",
             kids = {
              {
               k = "row",
               gap = 4,
               ai = "e",
               hot = "spd",
               kids = {
                {
                 k = "t",
                 src = "spd",
                 f = "xl",
                 c = "text",
                 h = 36,
                },
                {
                 k = "t",
                 src = "unit",
                 c = "muted",
                },
               },
              },
              {
               k = "col",
               gap = 2,
               kids = {
                {
                 k = "bar",
                 src = "rpm",
                 w = 110,
                 h = 4,
                },
                {
                 k = "t",
                 src = "rpmt",
                 c = "muted",
                },
               },
              },
             },
            },
            {
             k = "col",
             w = 120,
             jc = "b",
             kids = {
              {
               k = "row",
               gap = 4,
               kids = {
                {
                 k = "row",
                 w = 28,
                 h = 28,
                 jc = "c",
                 bg = "bg",
                 bd = "border",
                 r = 6,
                 hot = "gear",
                 kids = {
                  {
                   k = "t",
                   src = "gear",
                   c = "text",
                  },
                 },
                },
                {
                 k = "ib",
                 v = "eng",
                },
                {
                 k = "ib",
                 v = "key",
                },
               },
              },
              {
               k = "row",
               h = 24,
               gap = 4,
               hot = "fuel",
               when = "fuel",
               kids = {
                {
                 k = "ic",
                 v = "fside",
                 s = 10,
                },
                {
                 k = "ic",
                 v = "fuel",
                },
                {
                 k = "bar",
                 src = "fuel",
                 w = 36,
                 h = 4,
                },
                {
                 k = "sp",
                 grow = 1,
                },
                {
                 k = "t",
                 src = "fuelpct",
                 c = "auto",
                },
               },
              },
             },
            },
           },
          },
          {
           k = "col",
           grow = 1,
           jc = "b",
           kids = {
            {
             k = "row",
             h = 29,
             jc = "b",
             gap = 8,
             kids = {
              {
               k = "row",
               gap = 8,
               kids = {
                {
                 k = "dot",
                },
                {
                 k = "t",
                 src = "status",
                 c = "text",
                 hot = "status",
                },
                {
                 k = "t",
                 src = "trip",
                 c = "accent",
                 shrink = 1,
                },
                {
                 k = "bar",
                 src = "route",
                 w = 64,
                 h = 4,
                },
               },
              },
              {
               k = "row",
               gap = 6,
               kids = {
                {
                 k = "btn",
                 v = "detour",
                 h = 29,
                 px = 10,
                },
                {
                 k = "btn",
                 v = "main",
                 h = 29,
                 px = 10,
                },
               },
              },
             },
            },
            {
             k = "row",
             h = 29,
             jc = "b",
             gap = 8,
             kids = {
              {
               k = "row",
               gap = 8,
               kids = {
                {
                 k = "row",
                 h = 29,
                 pad = { 0, 8 },
                 gap = 6,
                 bg = "bg",
                 bd = "border",
                 r = 6,
                 hot = "cap",
                 kids = {
                  {
                   k = "t",
                   src = "lbl:cap",
                   c = "muted",
                  },
                  {
                   k = "t",
                   src = "capv",
                   c = "accent",
                  },
                 },
                },
                {
                 k = "row",
                 gap = 4,
                 kids = {
                  {
                   k = "t",
                   src = "lbl:time",
                   c = "muted",
                  },
                  {
                   k = "t",
                   src = "time",
                   c = "text",
                  },
                 },
                },
                {
                 k = "row",
                 gap = 4,
                 hot = "eta",
                 kids = {
                  {
                   k = "t",
                   src = "lbl:eta",
                   c = "muted",
                  },
                  {
                   k = "t",
                   src = "eta",
                   c = "text",
                  },
                 },
                },
               },
              },
              {
               k = "row",
               gap = 6,
               kids = {
                {
                 k = "t",
                 src = "lbl:gear",
                 c = "muted",
                },
                {
                 k = "seg",
                 h = 29,
                 px = 6,
                },
               },
              },
              {
               k = "row",
               gap = 4,
               kids = {
                {
                 k = "btn",
                 v = "more",
                 h = 29,
                 px = 8,
                },
                {
                 k = "ib",
                 v = "fold",
                },
               },
              },
             },
            },
           },
          },
         },
        },
       },
      },
     },
    },
   },
   drawer = {
    blocks = {
     {
      at = "bc",
      node = {
       k = "row",
       h = 82,
       pad = { 8, 10 },
       gap = 14,
       ai = "x",
       bg = "bg",
       bd = "border",
       r = 6,
       kids = {
        {
         k = "row",
         gap = 8,
         ai = "x",
         kids = {
          {
           k = "col",
           jc = "b",
           kids = {
            {
             k = "row",
             gap = 4,
             ai = "e",
             hot = "spd",
             kids = {
              {
               k = "t",
               src = "spd",
               f = "xl",
               c = "text",
               h = 36,
              },
              {
               k = "t",
               src = "unit",
               c = "muted",
              },
             },
            },
            {
             k = "col",
             gap = 2,
             kids = {
              {
               k = "bar",
               src = "rpm",
               w = 110,
               h = 4,
              },
              {
               k = "t",
               src = "rpmt",
               c = "muted",
              },
             },
            },
           },
          },
          {
           k = "col",
           w = 120,
           jc = "b",
           kids = {
            {
             k = "row",
             gap = 4,
             kids = {
              {
               k = "row",
               w = 28,
               h = 28,
               jc = "c",
               bg = "bg",
               bd = "border",
               r = 6,
               hot = "gear",
               kids = {
                {
                 k = "t",
                 src = "gear",
                 c = "text",
                },
               },
              },
              {
               k = "ib",
               v = "eng",
              },
              {
               k = "ib",
               v = "key",
              },
             },
            },
            {
             k = "row",
             h = 24,
             gap = 4,
             hot = "fuel",
             when = "fuel",
             kids = {
              {
               k = "ic",
               v = "fside",
               s = 10,
              },
              {
               k = "ic",
               v = "fuel",
              },
              {
               k = "bar",
               src = "fuel",
               w = 36,
               h = 4,
              },
              {
               k = "sp",
               grow = 1,
              },
              {
               k = "t",
               src = "fuelpct",
               c = "auto",
              },
             },
            },
           },
          },
         },
        },
        {
         k = "col",
         grow = 1,
         jc = "b",
         kids = {
          {
           k = "row",
           h = 29,
           jc = "b",
           gap = 8,
           kids = {
            {
             k = "row",
             gap = 8,
             kids = {
              {
               k = "dot",
              },
              {
               k = "t",
               src = "status",
               c = "text",
               hot = "status",
              },
              {
               k = "t",
               src = "trip",
               c = "accent",
               shrink = 1,
              },
              {
               k = "bar",
               src = "route",
               w = 64,
               h = 4,
              },
             },
            },
            {
             k = "row",
             gap = 6,
             kids = {
              {
               k = "btn",
               v = "detour",
               h = 29,
               px = 10,
              },
              {
               k = "btn",
               v = "main",
               h = 29,
               px = 10,
              },
             },
            },
           },
          },
          {
           k = "row",
           h = 29,
           jc = "b",
           gap = 8,
           kids = {
            {
             k = "row",
             gap = 8,
             kids = {
              {
               k = "row",
               h = 29,
               pad = { 0, 8 },
               gap = 6,
               bg = "bg",
               bd = "border",
               r = 6,
               hot = "cap",
               kids = {
                {
                 k = "t",
                 src = "lbl:cap",
                 c = "muted",
                },
                {
                 k = "t",
                 src = "capv",
                 c = "accent",
                },
               },
              },
              {
               k = "row",
               gap = 4,
               kids = {
                {
                 k = "t",
                 src = "lbl:time",
                 c = "muted",
                },
                {
                 k = "t",
                 src = "time",
                 c = "text",
                },
               },
              },
              {
               k = "row",
               gap = 4,
               hot = "eta",
               kids = {
                {
                 k = "t",
                 src = "lbl:eta",
                 c = "muted",
                },
                {
                 k = "t",
                 src = "eta",
                 c = "text",
                },
               },
              },
             },
            },
            {
             k = "row",
             gap = 6,
             kids = {
              {
               k = "t",
               src = "lbl:gear",
               c = "muted",
              },
              {
               k = "seg",
               h = 29,
               px = 6,
              },
             },
            },
            {
             k = "row",
             gap = 4,
             kids = {
              {
               k = "btn",
               v = "more",
               h = 29,
               px = 8,
              },
              {
               k = "ib",
               v = "fold",
              },
             },
            },
           },
          },
         },
        },
       },
      },
     },
    },
   },
   fold = {
    blocks = {
     {
      at = "bc",
      node = {
       k = "row",
       h = 82,
       pad = { 8, 10 },
       gap = 14,
       ai = "x",
       bg = "bg",
       bd = "border",
       r = 6,
       kids = {
        {
         k = "row",
         gap = 8,
         ai = "x",
         kids = {
          {
           k = "col",
           jc = "b",
           kids = {
            {
             k = "row",
             gap = 4,
             ai = "e",
             hot = "spd",
             kids = {
              {
               k = "t",
               src = "spd",
               f = "xl",
               c = "text",
               h = 36,
              },
              {
               k = "t",
               src = "unit",
               c = "muted",
              },
             },
            },
            {
             k = "col",
             gap = 2,
             kids = {
              {
               k = "bar",
               src = "rpm",
               w = 110,
               h = 4,
              },
              {
               k = "t",
               src = "rpmt",
               c = "muted",
              },
             },
            },
           },
          },
          {
           k = "col",
           w = 120,
           jc = "b",
           kids = {
            {
             k = "row",
             gap = 4,
             kids = {
              {
               k = "row",
               w = 28,
               h = 28,
               jc = "c",
               bg = "bg",
               bd = "border",
               r = 6,
               hot = "gear",
               kids = {
                {
                 k = "t",
                 src = "gear",
                 c = "text",
                },
               },
              },
              {
               k = "ib",
               v = "eng",
              },
              {
               k = "ib",
               v = "key",
              },
             },
            },
            {
             k = "row",
             h = 24,
             gap = 4,
             hot = "fuel",
             when = "fuel",
             kids = {
              {
               k = "ic",
               v = "fside",
               s = 10,
              },
              {
               k = "ic",
               v = "fuel",
              },
              {
               k = "bar",
               src = "fuel",
               w = 36,
               h = 4,
              },
              {
               k = "sp",
               grow = 1,
              },
              {
               k = "t",
               src = "fuelpct",
               c = "auto",
              },
             },
            },
           },
          },
         },
        },
        {
         k = "col",
         jc = "b",
         kids = {
          {
           k = "row",
           h = 30,
           pad = { 0, 0, 0, 10 },
           gap = 8,
           bg = "bg",
           bd = "border",
           r = 10,
           kids = {
            {
             k = "dot",
            },
            {
             k = "t",
             src = "status",
             c = "text",
             hot = "status",
            },
            {
             k = "t",
             src = "time",
             c = "text",
            },
            {
             k = "sp",
             grow = 1,
            },
            {
             k = "ib",
             v = "unfold",
             b = 0,
            },
           },
          },
          {
           k = "row",
           h = 28,
           gap = 6,
           kids = {
            {
             k = "ib",
             v = "bat",
             b = 0,
            },
            {
             k = "row",
             gap = 4,
             kids = {
              {
               k = "ib",
               v = "door",
              },
              {
               k = "ib",
               v = "lamp",
              },
              {
               k = "ib",
               v = "trunk",
              },
              {
               k = "ib",
               v = "radio",
              },
              {
               k = "ib",
               v = "heat",
              },
             },
            },
            {
             k = "row",
             gap = 4,
             hot = "cc",
             kids = {
              {
               k = "ic",
               v = "cc",
              },
              {
               k = "t",
               src = "ccv",
               c = "auto",
              },
             },
            },
           },
          },
         },
        },
       },
      },
     },
    },
   },
  },
 },
 R1 = {
  schema = 1,
  id = "r1",
  atlas = {
   files = {
    amber = {
     ["1x"] = "r1_amber_1x.png",
     ["2x"] = "r1_amber_2x.png",
    },
    green = {
     ["1x"] = "r1_green_1x.png",
     ["2x"] = "r1_green_2x.png",
    },
    white = {
     ["1x"] = "r1_white_1x.png",
     ["2x"] = "r1_white_2x.png",
    },
    ivory = {
     ["1x"] = "r1_ivory_1x.png",
     ["2x"] = "r1_ivory_2x.png",
    },
   },
   w = 1024,
   h = 512,
   gap = 2,
   cells = {
    bl_door = { 849, 301, 30, 30 },
    bl_heat = { 881, 301, 30, 30 },
    bl_lamp = { 913, 301, 30, 30 },
    bl_radio = { 945, 301, 30, 30 },
    bl_trunk = { 977, 301, 30, 30 },
    ccIcon = { 157, 338, 14, 14 },
    dnF_fold = { 201, 301, 34, 35 },
    dn_animal = { 237, 301, 34, 35 },
    dn_auto = { 273, 301, 34, 35 },
    dn_chain = { 89, 301, 64, 35 },
    dn_corpse = { 309, 301, 34, 35 },
    dn_door = { 345, 301, 34, 35 },
    dn_eng = { 1, 301, 86, 35 },
    dn_fold = { 381, 301, 34, 35 },
    dn_g1 = { 417, 301, 34, 35 },
    dn_g2 = { 453, 301, 34, 35 },
    dn_g3 = { 489, 301, 34, 35 },
    dn_g4 = { 155, 301, 44, 35 },
    dn_heat = { 525, 301, 34, 35 },
    dn_home = { 561, 301, 34, 35 },
    dn_lamp = { 597, 301, 34, 35 },
    dn_main = { 797, 151, 106, 35 },
    dn_radio = { 633, 301, 34, 35 },
    dn_speed = { 669, 301, 34, 35 },
    dn_theme = { 705, 301, 34, 35 },
    dn_trunk = { 741, 301, 34, 35 },
    dn_vol = { 777, 301, 34, 35 },
    dn_zombie = { 813, 301, 34, 35 },
    face_kmh = { 149, 151, 132, 132 },
    face_mph = { 283, 151, 132, 132 },
    foldR = { 1, 151, 146, 148 },
    hubM = { 173, 338, 12, 12 },
    hubS = { 19, 338, 18, 18 },
    hubT = { 139, 338, 16, 16 },
    ign_EMPTY = { 417, 151, 80, 62 },
    ign_OFF = { 499, 151, 80, 62 },
    ign_ON = { 581, 151, 80, 62 },
    ign_WIRE = { 663, 151, 80, 62 },
    knob = { 1, 338, 16, 24 },
    mainDanger = { 905, 151, 106, 35 },
    shellL = { 1, 1, 540, 148 },
    shellR = { 543, 1, 420, 148 },
    soft = { 745, 151, 50, 44 },
    st_dot = { 187, 338, 9, 9 },
    st_ring = { 198, 338, 9, 9 },
    st_sq = { 209, 338, 9, 9 },
    st_tri = { 220, 338, 9, 9 },
    triL = { 231, 338, 6, 8 },
    triR = { 239, 338, 6, 8 },
    wl_batt = { 39, 338, 18, 18 },
    wl_bulb = { 59, 338, 18, 18 },
    wl_door = { 79, 338, 18, 18 },
    wl_engine = { 99, 338, 18, 18 },
    wl_fuel = { 119, 338, 18, 18 },
   },
  },
  singles = {
   needle = {
    file = "r_needle.png",
    size = { 16, 128 },
   },
   needleEdge = {
    file = "r_needle_edge.png",
    size = { 16, 128 },
   },
   captri = {
    file = "r_captri.png",
    size = { 49, 38 },
   },
  },
  edgeInk = {
   amber = { "lampBg", 0.78 },
   green = { "lampBg", 0.78 },
   white = { "lampBg", 0.78 },
   ivory = { "face", 1 },
  },
  variants = {
   full = {
    faces = {
     kmh = {
      cell = "face_kmh",
      at = { 138, 8 },
     },
     mph = {
      cell = "face_mph",
      at = { 138, 8 },
     },
    },
    lamps = {
     {
      id = "engine",
      rect = { 368, 12, 18, 18 },
      cell = "wl_engine",
      on = "danger",
      off = "inkDim",
      offAlpha = 0.32,
     },
     {
      id = "batt",
      rect = { 402, 12, 18, 18 },
      cell = "wl_batt",
      on = "warn",
      off = "inkDim",
      offAlpha = 0.32,
     },
     {
      id = "door",
      rect = { 436, 12, 18, 18 },
      cell = "wl_door",
      on = "warn",
      off = "inkDim",
      offAlpha = 0.32,
     },
     {
      id = "bulb",
      rect = { 470, 12, 18, 18 },
      cell = "wl_bulb",
      on = "warn",
      off = "inkDim",
      offAlpha = 0.32,
     },
     {
      id = "fuel",
      rect = { 504, 12, 18, 18 },
      cell = "wl_fuel",
      on = "warn",
      off = "inkDim",
      offAlpha = 0.32,
     },
    },
    needles = {
     {
      id = "rpm",
      pivot = { 78, 76 },
      len = 47,
      tail = 10,
      base = 3.2,
      a0 = -120,
      a1 = 120,
      max = 7,
      quad = {
       w = 5.12,
       u0 = -11.9,
       u1 = 48.9,
      },
      tex = "needle",
      edge = "needleEdge",
      ink = "needle",
      shadow = { 1.2, 1.8, 0.35 },
     },
     {
      id = "spd",
      pivot = { 204, 74 },
      len = 58,
      tail = 9,
      base = 3.2,
      a0 = -120,
      a1 = 120,
      max = {
       kmh = 120,
       mph = 80,
      },
      quad = {
       w = 5.12,
       u0 = -11.233,
       u1 = 60.233,
      },
      tex = "needle",
      edge = "needleEdge",
      ink = "needle",
      shadow = { 1.2, 1.8, 0.35 },
     },
     {
      id = "fuel",
      pivot = { 310, 50 },
      len = 19,
      tail = 5,
      base = 2.6,
      a0 = -55,
      a1 = 55,
      max = 1,
      quad = {
       w = 4.16,
       u0 = -5.8,
       u1 = 19.8,
      },
      tex = "needle",
      edge = "needleEdge",
      ink = "needle",
      shadow = { 1.2, 1.8, 0.35 },
     },
     {
      id = "bat",
      pivot = { 310, 114 },
      len = 19,
      tail = 5,
      base = 2.6,
      a0 = -55,
      a1 = 55,
      max = 1,
      quad = {
       w = 4.16,
       u0 = -5.8,
       u1 = 19.8,
      },
      tex = "needle",
      edge = "needleEdge",
      ink = "needle",
      shadow = { 1.2, 1.8, 0.35 },
     },
    },
    caps = {
     {
      id = "cap",
      pivot = { 204, 74 },
      a0 = -120,
      a1 = 120,
      max = {
       kmh = 120,
       mph = 80,
      },
      tex = "captri",
      quad = {
       w = 12.208,
       u0 = 58,
       u1 = 67.5,
      },
      ink = "ink",
     },
    },
    hubs = {
     {
      cell = "hubT",
      pivot = { 78, 76 },
     },
     {
      cell = "hubS",
      pivot = { 204, 74 },
     },
     {
      cell = "hubM",
      pivot = { 310, 50 },
     },
     {
      cell = "hubM",
      pivot = { 310, 114 },
     },
    },
    size = { 960, 148 },
    base = {
     {
      cell = "shellL",
      at = { 0, 0 },
     },
     {
      cell = "shellR",
      at = { 540, 0 },
     },
    },
    targets = {
     {
      id = "key",
      rect = { 360, 40, 80, 62 },
      states = {
       ON = {
        cell = "ign_ON",
        at = { 360, 40 },
       },
       OFF = {
        cell = "ign_OFF",
        at = { 360, 40 },
       },
       EMPTY = {
        cell = "ign_EMPTY",
        at = { 360, 40 },
       },
       WIRE = {
        cell = "ign_WIRE",
        at = { 360, 40 },
       },
      },
      tip = true,
     },
     {
      id = "eng",
      rect = { 448, 56, 82, 30 },
      down = {
       cell = "dn_eng",
       at = { 446, 56 },
      },
      lamp = { 482, 59, 14, 3 },
     },
     {
      id = "door",
      rect = { 360, 108, 30, 30 },
      down = {
       cell = "dn_door",
       at = { 358, 108 },
      },
      lamp = { 368, 111, 14, 3 },
      blind = {
       cell = "bl_door",
       at = { 360, 108 },
      },
     },
     {
      id = "lamp",
      rect = { 395, 108, 30, 30 },
      down = {
       cell = "dn_lamp",
       at = { 393, 108 },
      },
      lamp = { 403, 111, 14, 3 },
      blind = {
       cell = "bl_lamp",
       at = { 395, 108 },
      },
     },
     {
      id = "radio",
      rect = { 430, 108, 30, 30 },
      down = {
       cell = "dn_radio",
       at = { 428, 108 },
      },
      lamp = { 438, 111, 14, 3 },
      blind = {
       cell = "bl_radio",
       at = { 430, 108 },
      },
     },
     {
      id = "heat",
      rect = { 465, 108, 30, 30 },
      down = {
       cell = "dn_heat",
       at = { 463, 108 },
      },
      lamp = { 473, 111, 14, 3 },
      blind = {
       cell = "bl_heat",
       at = { 465, 108 },
      },
     },
     {
      id = "trunk",
      rect = { 500, 108, 30, 30 },
      down = {
       cell = "dn_trunk",
       at = { 498, 108 },
      },
      lamp = { 508, 111, 14, 3 },
      blind = {
       cell = "bl_trunk",
       at = { 500, 108 },
      },
     },
     {
      id = "main",
      rect = { 546, 68, 102, 30 },
      down = {
       cell = "dn_main",
       at = { 544, 68 },
      },
      lamp = { 590, 71, 14, 3 },
      label = {
       rect = { 555, 79, 84, 14 },
       size = 14,
       ink = "keyInk",
       align = "c",
       downDy = 2,
      },
      alt = {
       danger = {
        cell = "mainDanger",
        at = { 544, 68 },
        ink = "danger",
        lampInk = "danger",
       },
      },
     },
     {
      id = "g1",
      rect = { 688, 68, 30, 30 },
      down = {
       cell = "dn_g1",
       at = { 686, 68 },
      },
      lamp = { 696, 71, 14, 3 },
      label = {
       rect = { 694, 79, 18, 14 },
       size = 14,
       ink = "keyInk",
       align = "c",
       downDy = 2,
      },
     },
     {
      id = "g2",
      rect = { 722, 68, 30, 30 },
      down = {
       cell = "dn_g2",
       at = { 720, 68 },
      },
      lamp = { 730, 71, 14, 3 },
      label = {
       rect = { 728, 79, 18, 14 },
       size = 14,
       ink = "keyInk",
       align = "c",
       downDy = 2,
      },
     },
     {
      id = "g3",
      rect = { 756, 68, 30, 30 },
      down = {
       cell = "dn_g3",
       at = { 754, 68 },
      },
      lamp = { 764, 71, 14, 3 },
      label = {
       rect = { 762, 79, 18, 14 },
       size = 14,
       ink = "keyInk",
       align = "c",
       downDy = 2,
      },
     },
     {
      id = "g4",
      rect = { 790, 68, 40, 30 },
      down = {
       cell = "dn_g4",
       at = { 788, 68 },
      },
      lamp = { 803, 71, 14, 3 },
      label = {
       rect = { 796, 79, 28, 14 },
       size = 14,
       ink = "keyInk",
       align = "c",
       downDy = 2,
      },
     },
     {
      id = "chain",
      rect = { 850, 68, 60, 30 },
      down = {
       cell = "dn_chain",
       at = { 848, 68 },
      },
      label = {
       rect = { 876, 79, 28, 14 },
       size = 14,
       ink = "keyInk",
       align = "l",
       downDy = 2,
      },
     },
     {
      id = "home",
      rect = { 914, 68, 30, 30 },
      down = {
       cell = "dn_home",
       at = { 912, 68 },
      },
     },
     {
      id = "zombie",
      rect = { 546, 103, 30, 30 },
      down = {
       cell = "dn_zombie",
       at = { 544, 103 },
      },
      lamp = { 554, 106, 14, 3 },
     },
     {
      id = "corpse",
      rect = { 580, 103, 30, 30 },
      down = {
       cell = "dn_corpse",
       at = { 578, 103 },
      },
      lamp = { 588, 106, 14, 3 },
     },
     {
      id = "auto",
      rect = { 614, 103, 30, 30 },
      down = {
       cell = "dn_auto",
       at = { 612, 103 },
      },
      lamp = { 622, 106, 14, 3 },
     },
     {
      id = "animal",
      rect = { 648, 103, 30, 30 },
      down = {
       cell = "dn_animal",
       at = { 646, 103 },
      },
      lamp = { 656, 106, 14, 3 },
     },
     {
      id = "speed",
      rect = { 682, 103, 30, 30 },
      down = {
       cell = "dn_speed",
       at = { 680, 103 },
      },
      lamp = { 690, 106, 14, 3 },
     },
     {
      id = "vol",
      rect = { 747, 103, 30, 30 },
      down = {
       cell = "dn_vol",
       at = { 745, 103 },
      },
      lamp = { 755, 106, 14, 3 },
     },
     {
      id = "volume",
      rect = { 781, 103, 64, 30 },
     },
     {
      id = "theme",
      rect = { 880, 103, 30, 30 },
      down = {
       cell = "dn_theme",
       at = { 878, 103 },
      },
     },
     {
      id = "fold",
      rect = { 914, 103, 30, 30 },
      down = {
       cell = "dn_fold",
       at = { 912, 103 },
      },
     },
     {
      id = "detour",
      rect = { 890, 17, 48, 42 },
      when = "blocked",
      cell = {
       cell = "soft",
       at = { 889, 16 },
      },
      label = {
       rect = { 894, 38, 40, 16 },
       size = 12,
       ink = "lcdInk",
       align = "c",
       downDy = 0,
      },
     },
     {
      id = "status",
      rect = { 573, 17, 361, 20 },
      tip = true,
     },
     {
      id = "cap",
      rect = { 556, 39, 89, 20 },
      tip = true,
     },
     {
      id = "eta",
      rect = { 786, 39, 109, 20 },
      tip = true,
     },
     {
      id = "bat",
      rect = { 282, 78, 56, 56 },
      tip = true,
     },
     {
      id = "fuel",
      rect = { 282, 14, 56, 56 },
      tip = true,
     },
     {
      id = "gear",
      rect = { 173, 102, 22, 22 },
      tip = true,
     },
     {
      id = "cc",
      rect = { 195, 102, 40, 22 },
      tip = true,
     },
    },
    glyphs = {
     {
      id = "status",
      rect = { 556, 22, 9, 9 },
      cells = {
       dot = "st_dot",
       ring = "st_ring",
       sq = "st_sq",
       tri = "st_tri",
      },
      ink = "lcdInk",
     },
     {
      id = "cc",
      rect = { 197, 106, 14, 14 },
      cell = "ccIcon",
      on = "lcdInk",
      off = "lcdInkDim",
     },
     {
      id = "fside",
      ink = "ink",
      left = {
       cell = "triL",
       at = { 302, 57 },
      },
      right = {
       cell = "triR",
       at = { 315, 57 },
      },
     },
    },
    texts = {
     {
      id = "status",
      rect = { 573, 17, 361, 20 },
      size = 16,
      ink = "lcdInk",
      align = "l",
     },
     {
      id = "trip",
      follow = "status",
      gap = 14,
      size = 16,
      ink = "lcdInk",
      align = "l",
     },
     {
      id = "cap",
      rect = { 556, 39, 89, 20 },
      size = 14,
      ink = "lcdInk",
      labelInk = "lcdInkDim",
      gap = 5,
      align = "l",
     },
     {
      id = "time",
      rect = { 665, 39, 101, 20 },
      size = 14,
      ink = "lcdInk",
      labelInk = "lcdInkDim",
      gap = 5,
      align = "l",
     },
     {
      id = "eta",
      rect = { 786, 39, 109, 20 },
      size = 14,
      ink = "lcdInk",
      labelInk = "lcdInkDim",
      gap = 5,
      align = "l",
     },
     {
      id = "tag",
      rect = { 650, 73, 34, 20 },
      size = 14,
      ink = "keyInk",
      alpha = 0.7,
      align = "r",
     },
     {
      id = "gear",
      rect = { 178, 106, 14, 14 },
      size = 14,
      ink = "lcdInk",
      align = "l",
     },
     {
      id = "ccv",
      rect = { 212, 106, 18, 14 },
      size = 14,
      ink = "lcdInk",
      off = "lcdInkDim",
      align = "r",
     },
    },
    volume = {
     rect = { 781, 103, 64, 30 },
     track = { 781, 116, 64, 4 },
     x0 = 781,
     x1 = 845,
     fillInk = "lamp",
     mutedInk = "lampBg",
     knob = {
      cell = "knob",
      ax = 8,
      y = 106,
     },
    },
    clipWhenDetour = 884,
   },
   fold = {
    faces = {
     kmh = {
      cell = "face_kmh",
      at = { 138, 8 },
     },
     mph = {
      cell = "face_mph",
      at = { 138, 8 },
     },
    },
    lamps = {
     {
      id = "engine",
      rect = { 368, 12, 18, 18 },
      cell = "wl_engine",
      on = "danger",
      off = "inkDim",
      offAlpha = 0.32,
     },
     {
      id = "batt",
      rect = { 402, 12, 18, 18 },
      cell = "wl_batt",
      on = "warn",
      off = "inkDim",
      offAlpha = 0.32,
     },
     {
      id = "door",
      rect = { 436, 12, 18, 18 },
      cell = "wl_door",
      on = "warn",
      off = "inkDim",
      offAlpha = 0.32,
     },
     {
      id = "bulb",
      rect = { 470, 12, 18, 18 },
      cell = "wl_bulb",
      on = "warn",
      off = "inkDim",
      offAlpha = 0.32,
     },
     {
      id = "fuel",
      rect = { 504, 12, 18, 18 },
      cell = "wl_fuel",
      on = "warn",
      off = "inkDim",
      offAlpha = 0.32,
     },
    },
    needles = {
     {
      id = "rpm",
      pivot = { 78, 76 },
      len = 47,
      tail = 10,
      base = 3.2,
      a0 = -120,
      a1 = 120,
      max = 7,
      quad = {
       w = 5.12,
       u0 = -11.9,
       u1 = 48.9,
      },
      tex = "needle",
      edge = "needleEdge",
      ink = "needle",
      shadow = { 1.2, 1.8, 0.35 },
     },
     {
      id = "spd",
      pivot = { 204, 74 },
      len = 58,
      tail = 9,
      base = 3.2,
      a0 = -120,
      a1 = 120,
      max = {
       kmh = 120,
       mph = 80,
      },
      quad = {
       w = 5.12,
       u0 = -11.233,
       u1 = 60.233,
      },
      tex = "needle",
      edge = "needleEdge",
      ink = "needle",
      shadow = { 1.2, 1.8, 0.35 },
     },
     {
      id = "fuel",
      pivot = { 310, 50 },
      len = 19,
      tail = 5,
      base = 2.6,
      a0 = -55,
      a1 = 55,
      max = 1,
      quad = {
       w = 4.16,
       u0 = -5.8,
       u1 = 19.8,
      },
      tex = "needle",
      edge = "needleEdge",
      ink = "needle",
      shadow = { 1.2, 1.8, 0.35 },
     },
     {
      id = "bat",
      pivot = { 310, 114 },
      len = 19,
      tail = 5,
      base = 2.6,
      a0 = -55,
      a1 = 55,
      max = 1,
      quad = {
       w = 4.16,
       u0 = -5.8,
       u1 = 19.8,
      },
      tex = "needle",
      edge = "needleEdge",
      ink = "needle",
      shadow = { 1.2, 1.8, 0.35 },
     },
    },
    caps = {
     {
      id = "cap",
      pivot = { 204, 74 },
      a0 = -120,
      a1 = 120,
      max = {
       kmh = 120,
       mph = 80,
      },
      tex = "captri",
      quad = {
       w = 12.208,
       u0 = 58,
       u1 = 67.5,
      },
      ink = "ink",
     },
    },
    hubs = {
     {
      cell = "hubT",
      pivot = { 78, 76 },
     },
     {
      cell = "hubS",
      pivot = { 204, 74 },
     },
     {
      cell = "hubM",
      pivot = { 310, 50 },
     },
     {
      cell = "hubM",
      pivot = { 310, 114 },
     },
    },
    size = { 686, 148 },
    base = {
     {
      cell = "shellL",
      at = { 0, 0 },
     },
     {
      cell = "foldR",
      at = { 540, 0 },
     },
    },
    targets = {
     {
      id = "key",
      rect = { 360, 40, 80, 62 },
      states = {
       ON = {
        cell = "ign_ON",
        at = { 360, 40 },
       },
       OFF = {
        cell = "ign_OFF",
        at = { 360, 40 },
       },
       EMPTY = {
        cell = "ign_EMPTY",
        at = { 360, 40 },
       },
       WIRE = {
        cell = "ign_WIRE",
        at = { 360, 40 },
       },
      },
      tip = true,
     },
     {
      id = "eng",
      rect = { 448, 56, 82, 30 },
      down = {
       cell = "dn_eng",
       at = { 446, 56 },
      },
      lamp = { 482, 59, 14, 3 },
     },
     {
      id = "door",
      rect = { 360, 108, 30, 30 },
      down = {
       cell = "dn_door",
       at = { 358, 108 },
      },
      lamp = { 368, 111, 14, 3 },
      blind = {
       cell = "bl_door",
       at = { 360, 108 },
      },
     },
     {
      id = "lamp",
      rect = { 395, 108, 30, 30 },
      down = {
       cell = "dn_lamp",
       at = { 393, 108 },
      },
      lamp = { 403, 111, 14, 3 },
      blind = {
       cell = "bl_lamp",
       at = { 395, 108 },
      },
     },
     {
      id = "radio",
      rect = { 430, 108, 30, 30 },
      down = {
       cell = "dn_radio",
       at = { 428, 108 },
      },
      lamp = { 438, 111, 14, 3 },
      blind = {
       cell = "bl_radio",
       at = { 430, 108 },
      },
     },
     {
      id = "heat",
      rect = { 465, 108, 30, 30 },
      down = {
       cell = "dn_heat",
       at = { 463, 108 },
      },
      lamp = { 473, 111, 14, 3 },
      blind = {
       cell = "bl_heat",
       at = { 465, 108 },
      },
     },
     {
      id = "trunk",
      rect = { 500, 108, 30, 30 },
      down = {
       cell = "dn_trunk",
       at = { 498, 108 },
      },
      lamp = { 508, 111, 14, 3 },
      blind = {
       cell = "bl_trunk",
       at = { 500, 108 },
      },
     },
     {
      id = "fold",
      rect = { 640, 104, 30, 30 },
      down = {
       cell = "dnF_fold",
       at = { 638, 104 },
      },
     },
     {
      id = "status",
      rect = { 546, 13, 124, 86 },
      tip = true,
     },
     {
      id = "bat",
      rect = { 282, 78, 56, 56 },
      tip = true,
     },
     {
      id = "fuel",
      rect = { 282, 14, 56, 56 },
      tip = true,
     },
     {
      id = "gear",
      rect = { 173, 102, 22, 22 },
      tip = true,
     },
     {
      id = "cc",
      rect = { 195, 102, 40, 22 },
      tip = true,
     },
    },
    glyphs = {
     {
      id = "status",
      rect = { 556, 36, 9, 9 },
      cells = {
       dot = "st_dot",
       ring = "st_ring",
       sq = "st_sq",
       tri = "st_tri",
      },
      ink = "lcdInk",
     },
     {
      id = "cc",
      rect = { 197, 106, 14, 14 },
      cell = "ccIcon",
      on = "lcdInk",
      off = "lcdInkDim",
     },
     {
      id = "fside",
      ink = "ink",
      left = {
       cell = "triL",
       at = { 302, 57 },
      },
      right = {
       cell = "triR",
       at = { 315, 57 },
      },
     },
    },
    texts = {
     {
      id = "status",
      rect = { 572, 30, 88, 20 },
      size = 16,
      ink = "lcdInk",
      align = "l",
     },
     {
      id = "time",
      rect = { 556, 62, 104, 20 },
      size = 14,
      ink = "lcdInk",
      labelInk = "lcdInkDim",
      gap = 5,
      align = "l",
     },
     {
      id = "gear",
      rect = { 178, 106, 14, 14 },
      size = 14,
      ink = "lcdInk",
      align = "l",
     },
     {
      id = "ccv",
      rect = { 212, 106, 18, 14 },
      size = 14,
      ink = "lcdInk",
      off = "lcdInkDim",
      align = "r",
     },
    },
   },
  },
 },
 R2 = {
  schema = 1,
  id = "r2",
  atlas = {
   files = {
    amber = {
     ["1x"] = "r2_amber_1x.png",
     ["2x"] = "r2_amber_2x.png",
    },
    green = {
     ["1x"] = "r2_green_1x.png",
     ["2x"] = "r2_green_2x.png",
    },
    white = {
     ["1x"] = "r2_white_1x.png",
     ["2x"] = "r2_white_2x.png",
    },
    ivory = {
     ["1x"] = "r2_ivory_1x.png",
     ["2x"] = "r2_ivory_2x.png",
    },
   },
   w = 1024,
   h = 512,
   gap = 2,
   cells = {
    bl_door = { 717, 252, 34, 34 },
    bl_heat = { 753, 252, 34, 34 },
    bl_lamp = { 789, 252, 34, 34 },
    bl_radio = { 825, 252, 34, 34 },
    bl_trunk = { 861, 252, 34, 34 },
    capTri = { 378, 293, 10, 10 },
    ccIcon = { 183, 293, 15, 15 },
    detour = { 395, 211, 48, 39 },
    dnF_fold = { 495, 211, 38, 39 },
    dn_animal = { 889, 211, 34, 39 },
    dn_auto = { 925, 211, 34, 39 },
    dn_chain = { 265, 211, 76, 39 },
    dn_corpse = { 961, 211, 34, 39 },
    dn_detour = { 445, 211, 48, 39 },
    dn_door = { 535, 211, 38, 39 },
    dn_fold = { 1, 252, 34, 39 },
    dn_g1 = { 775, 211, 36, 39 },
    dn_g2 = { 813, 211, 36, 39 },
    dn_g3 = { 851, 211, 36, 39 },
    dn_g4 = { 343, 211, 50, 39 },
    dn_heat = { 575, 211, 38, 39 },
    dn_home = { 615, 211, 38, 39 },
    dn_lamp = { 655, 211, 38, 39 },
    dn_main = { 1, 211, 130, 39 },
    dn_radio = { 695, 211, 38, 39 },
    dn_speed = { 37, 252, 34, 39 },
    dn_theme = { 73, 252, 34, 39 },
    dn_trunk = { 735, 211, 38, 39 },
    dn_vol = { 109, 252, 34, 39 },
    dn_zombie = { 145, 252, 34, 39 },
    face_kmh = { 181, 252, 266, 34 },
    face_mph = { 449, 252, 266, 34 },
    foldEdge = { 965, 1, 10, 148 },
    foldLcd = { 533, 151, 416, 50 },
    gFrame = { 1, 293, 15, 18 },
    gc_1 = { 18, 293, 13, 16 },
    gc_2 = { 33, 293, 13, 16 },
    gc_3 = { 48, 293, 13, 16 },
    gc_4 = { 63, 293, 13, 16 },
    gc_5 = { 78, 293, 13, 16 },
    gc_6 = { 93, 293, 13, 16 },
    gc_7 = { 108, 293, 13, 16 },
    gc_8 = { 123, 293, 13, 16 },
    gc_N = { 138, 293, 13, 16 },
    gc_P = { 153, 293, 13, 16 },
    gc_R = { 168, 293, 13, 16 },
    gd_1 = { 200, 293, 12, 14 },
    gd_2 = { 214, 293, 12, 14 },
    gd_3 = { 228, 293, 12, 14 },
    gd_4 = { 242, 293, 12, 14 },
    gd_5 = { 256, 293, 12, 14 },
    gd_6 = { 270, 293, 12, 14 },
    gd_7 = { 284, 293, 12, 14 },
    gd_8 = { 298, 293, 12, 14 },
    gd_N = { 312, 293, 12, 14 },
    gd_P = { 326, 293, 12, 14 },
    gd_R = { 340, 293, 12, 14 },
    hub = { 364, 293, 12, 12 },
    ign_EMPTY = { 189, 151, 84, 58 },
    ign_OFF = { 275, 151, 84, 58 },
    ign_ON = { 361, 151, 84, 58 },
    ign_WIRE = { 447, 151, 84, 58 },
    knob = { 897, 252, 16, 26 },
    lnRpm = { 354, 293, 8, 13 },
    lnSpd = { 915, 252, 8, 19 },
    mainDanger = { 133, 211, 130, 39 },
    shellL = { 1, 1, 638, 148 },
    shellR = { 641, 1, 322, 148 },
    st_dot = { 412, 293, 8, 8 },
    st_ring = { 390, 293, 9, 9 },
    st_sq = { 422, 293, 8, 8 },
    st_tri = { 401, 293, 9, 9 },
    tog_off = { 1, 151, 92, 58 },
    tog_on = { 95, 151, 92, 58 },
    triL = { 432, 293, 6, 6 },
    triR = { 440, 293, 6, 6 },
    wl_batt = { 925, 252, 18, 18 },
    wl_bulb = { 945, 252, 18, 18 },
    wl_door = { 965, 252, 18, 18 },
    wl_engine = { 985, 252, 18, 18 },
    wl_fuel = { 1005, 252, 18, 18 },
   },
  },
  singles = {
   needle = {
    file = "r_needle.png",
    size = { 16, 128 },
   },
   needleEdge = {
    file = "r_needle_edge.png",
    size = { 16, 128 },
   },
  },
  edgeInk = {
   amber = { "lampBg", 0.78 },
   green = { "lampBg", 0.78 },
   white = { "lampBg", 0.78 },
   ivory = { "face", 1 },
  },
  variants = {
   full = {
    faces = {
     kmh = {
      cell = "face_kmh",
      at = { 222, 35 },
     },
     mph = {
      cell = "face_mph",
      at = { 222, 35 },
     },
    },
    lamps = {
     {
      id = "engine",
      rect = { 423, 11, 18, 18 },
      cell = "wl_engine",
      on = "danger",
      off = "inkDim",
      offAlpha = 0.26,
     },
     {
      id = "batt",
      rect = { 455, 11, 18, 18 },
      cell = "wl_batt",
      on = "warn",
      off = "inkDim",
      offAlpha = 0.26,
     },
     {
      id = "door",
      rect = { 487, 11, 18, 18 },
      cell = "wl_door",
      on = "warn",
      off = "inkDim",
      offAlpha = 0.26,
     },
     {
      id = "bulb",
      rect = { 519, 11, 18, 18 },
      cell = "wl_bulb",
      on = "warn",
      off = "inkDim",
      offAlpha = 0.26,
     },
     {
      id = "fuel",
      rect = { 551, 11, 18, 18 },
      cell = "wl_fuel",
      on = "warn",
      off = "inkDim",
      offAlpha = 0.26,
     },
    },
    needles = {
     {
      id = "fuel",
      pivot = { 529, 86 },
      len = 33,
      tail = 4,
      base = 2.8,
      a0 = -52,
      a1 = 52,
      max = 1,
      quad = {
       w = 4.48,
       u0 = -5.233,
       u1 = 34.233,
      },
      tex = "needle",
      edge = "needleEdge",
      ink = "needle",
      shadow = { 1.1, 1.4, 0.38 },
     },
     {
      id = "bat",
      pivot = { 603, 86 },
      len = 31,
      tail = 4,
      base = 2.8,
      a0 = -46,
      a1 = 46,
      max = 1,
      quad = {
       w = 4.48,
       u0 = -5.167,
       u1 = 32.167,
      },
      tex = "needle",
      edge = "needleEdge",
      ink = "needle",
      shadow = { 1.1, 1.4, 0.38 },
     },
    },
    sliders = {
     {
      id = "spd",
      cell = "lnSpd",
      x0 = 238,
      x1 = 438,
      y = 41,
      ax = 4,
      max = {
       kmh = 120,
       mph = 80,
      },
     },
     {
      id = "rpm",
      cell = "lnRpm",
      x0 = 238,
      x1 = 438,
      y = 72,
      ax = 4,
      max = 7,
     },
     {
      id = "cap",
      cell = "capTri",
      x0 = 238,
      x1 = 438,
      y = 38,
      ax = 5,
      max = {
       kmh = 120,
       mph = 80,
      },
     },
    },
    hubs = {
     {
      cell = "hub",
      pivot = { 529, 86 },
     },
     {
      cell = "hub",
      pivot = { 603, 86 },
     },
    },
    gears = {
     rect = { 230, 11, 176, 18 },
     pitch = 16,
     order = { "P", "R", "N", "1", "2", "3", "4", "5", "6", "7", "8" },
     dim = {
      P = "gd_P",
      R = "gd_R",
      N = "gd_N",
      ["1"] = "gd_1",
      ["2"] = "gd_2",
      ["3"] = "gd_3",
      ["4"] = "gd_4",
      ["5"] = "gd_5",
      ["6"] = "gd_6",
      ["7"] = "gd_7",
      ["8"] = "gd_8",
     },
     cur = {
      P = "gc_P",
      R = "gc_R",
      N = "gc_N",
      ["1"] = "gc_1",
      ["2"] = "gc_2",
      ["3"] = "gc_3",
      ["4"] = "gc_4",
      ["5"] = "gc_5",
      ["6"] = "gc_6",
      ["7"] = "gc_7",
      ["8"] = "gc_8",
     },
     frame = "gFrame",
     dimInk = "inkDim",
     dimAlpha = 0.65,
     curInk = "lamp",
    },
    cruise = {
     rect = { 586, 11, 44, 18 },
     icon = {
      cell = "ccIcon",
      rect = { 590, 12, 15, 15 },
     },
     text = {
      rect = { 608, 12, 18, 16 },
      size = 14,
     },
     on = "lamp",
     off = "keyInk",
     offAlpha = 0.48,
     frameOn = true,
    },
    size = { 960, 148 },
    base = {
     {
      cell = "shellL",
      at = { 0, 0 },
     },
     {
      cell = "shellR",
      at = { 638, 0 },
     },
    },
    targets = {
     {
      id = "key",
      rect = { 18, 14, 84, 58 },
      states = {
       ON = {
        cell = "ign_ON",
        at = { 18, 14 },
       },
       OFF = {
        cell = "ign_OFF",
        at = { 18, 14 },
       },
       EMPTY = {
        cell = "ign_EMPTY",
        at = { 18, 14 },
       },
       WIRE = {
        cell = "ign_WIRE",
        at = { 18, 14 },
       },
      },
      tip = true,
     },
     {
      id = "eng",
      rect = { 114, 14, 92, 58 },
      states = {
       ON = {
        cell = "tog_on",
        at = { 114, 14 },
       },
       OFF = {
        cell = "tog_off",
        at = { 114, 14 },
       },
      },
     },
     {
      id = "door",
      rect = { 19, 101, 34, 34 },
      down = {
       cell = "dn_door",
       at = { 17, 101 },
      },
      lamp = { 28, 105, 16, 3 },
      blind = {
       cell = "bl_door",
       at = { 19, 101 },
      },
     },
     {
      id = "lamp",
      rect = { 57, 101, 34, 34 },
      down = {
       cell = "dn_lamp",
       at = { 55, 101 },
      },
      lamp = { 66, 105, 16, 3 },
      blind = {
       cell = "bl_lamp",
       at = { 57, 101 },
      },
     },
     {
      id = "radio",
      rect = { 95, 101, 34, 34 },
      down = {
       cell = "dn_radio",
       at = { 93, 101 },
      },
      lamp = { 104, 105, 16, 3 },
      blind = {
       cell = "bl_radio",
       at = { 95, 101 },
      },
     },
     {
      id = "heat",
      rect = { 133, 101, 34, 34 },
      down = {
       cell = "dn_heat",
       at = { 131, 101 },
      },
      lamp = { 142, 105, 16, 3 },
      blind = {
       cell = "bl_heat",
       at = { 133, 101 },
      },
     },
     {
      id = "trunk",
      rect = { 171, 101, 34, 34 },
      down = {
       cell = "dn_trunk",
       at = { 169, 101 },
      },
      lamp = { 180, 105, 16, 3 },
      blind = {
       cell = "bl_trunk",
       at = { 171, 101 },
      },
     },
     {
      id = "main",
      rect = { 654, 16, 126, 34 },
      down = {
       cell = "dn_main",
       at = { 652, 16 },
      },
      lamp = { 705, 20, 24, 3 },
      label = {
       rect = { 662, 29, 110, 14 },
       size = 14,
       ink = "keyInk",
       align = "c",
       downDy = 2,
      },
      alt = {
       danger = {
        cell = "mainDanger",
        at = { 652, 16 },
        ink = "danger",
        lampInk = "danger",
       },
      },
     },
     {
      id = "detour",
      rect = { 784, 16, 44, 34 },
      when = "blocked",
      cell = {
       cell = "detour",
       at = { 782, 16 },
      },
      down = {
       cell = "dn_detour",
       at = { 782, 16 },
      },
      lamp = { 798, 20, 16, 3 },
      label = {
       rect = { 788, 29, 36, 14 },
       size = 14,
       ink = "keyInk",
       align = "c",
       downDy = 2,
      },
     },
     {
      id = "chain",
      rect = { 832, 16, 72, 34 },
      down = {
       cell = "dn_chain",
       at = { 830, 16 },
      },
      label = {
       rect = { 857, 26, 43, 14 },
       size = 14,
       ink = "keyInk",
       align = "l",
       downDy = 2,
      },
     },
     {
      id = "home",
      rect = { 908, 16, 34, 34 },
      down = {
       cell = "dn_home",
       at = { 906, 16 },
      },
     },
     {
      id = "g1",
      rect = { 688, 58, 32, 34 },
      down = {
       cell = "dn_g1",
       at = { 686, 58 },
      },
      lamp = { 696, 62, 16, 3 },
      label = {
       rect = { 692, 71, 24, 14 },
       size = 14,
       ink = "keyInk",
       align = "c",
       downDy = 2,
       upAlpha = 0.72,
      },
     },
     {
      id = "g2",
      rect = { 724, 58, 32, 34 },
      down = {
       cell = "dn_g2",
       at = { 722, 58 },
      },
      lamp = { 732, 62, 16, 3 },
      label = {
       rect = { 728, 71, 24, 14 },
       size = 14,
       ink = "keyInk",
       align = "c",
       downDy = 2,
       upAlpha = 0.72,
      },
     },
     {
      id = "g3",
      rect = { 760, 58, 32, 34 },
      down = {
       cell = "dn_g3",
       at = { 758, 58 },
      },
      lamp = { 768, 62, 16, 3 },
      label = {
       rect = { 764, 71, 24, 14 },
       size = 14,
       ink = "keyInk",
       align = "c",
       downDy = 2,
       upAlpha = 0.72,
      },
     },
     {
      id = "g4",
      rect = { 796, 58, 46, 34 },
      down = {
       cell = "dn_g4",
       at = { 794, 58 },
      },
      lamp = { 811, 62, 16, 3 },
      label = {
       rect = { 800, 71, 38, 14 },
       size = 14,
       ink = "keyInk",
       align = "c",
       downDy = 2,
       upAlpha = 0.72,
      },
     },
     {
      id = "theme",
      rect = { 878, 58, 30, 34 },
      down = {
       cell = "dn_theme",
       at = { 876, 58 },
      },
     },
     {
      id = "fold",
      rect = { 912, 58, 30, 34 },
      down = {
       cell = "dn_fold",
       at = { 910, 58 },
      },
     },
     {
      id = "zombie",
      rect = { 654, 100, 30, 34 },
      down = {
       cell = "dn_zombie",
       at = { 652, 100 },
      },
      lamp = { 661, 104, 16, 3 },
     },
     {
      id = "corpse",
      rect = { 688, 100, 30, 34 },
      down = {
       cell = "dn_corpse",
       at = { 686, 100 },
      },
      lamp = { 695, 104, 16, 3 },
     },
     {
      id = "auto",
      rect = { 722, 100, 30, 34 },
      down = {
       cell = "dn_auto",
       at = { 720, 100 },
      },
      lamp = { 729, 104, 16, 3 },
     },
     {
      id = "animal",
      rect = { 756, 100, 30, 34 },
      down = {
       cell = "dn_animal",
       at = { 754, 100 },
      },
      lamp = { 763, 104, 16, 3 },
     },
     {
      id = "speed",
      rect = { 790, 100, 30, 34 },
      down = {
       cell = "dn_speed",
       at = { 788, 100 },
      },
      lamp = { 797, 104, 16, 3 },
     },
     {
      id = "vol",
      rect = { 836, 100, 30, 34 },
      down = {
       cell = "dn_vol",
       at = { 834, 100 },
      },
      lamp = { 843, 104, 16, 3 },
     },
     {
      id = "volume",
      rect = { 870, 100, 72, 34 },
     },
     {
      id = "status",
      rect = { 248, 101, 380, 18 },
      tip = true,
     },
     {
      id = "cap",
      rect = { 232, 121, 88, 18 },
      tip = true,
     },
     {
      id = "eta",
      rect = { 520, 121, 108, 18 },
      tip = true,
     },
     {
      id = "fuel",
      rect = { 489, 35, 80, 60 },
      tip = true,
     },
     {
      id = "bat",
      rect = { 569, 35, 69, 60 },
      tip = true,
     },
     {
      id = "gear",
      rect = { 230, 11, 176, 18 },
      tip = true,
     },
     {
      id = "cc",
      rect = { 586, 11, 44, 18 },
      tip = true,
     },
    },
    glyphs = {
     {
      id = "status",
      rect = { 232, 106, 9, 9 },
      cells = {
       dot = "st_dot",
       ring = "st_ring",
       sq = "st_sq",
       tri = "st_tri",
      },
      ink = "lcdInk",
     },
     {
      id = "fside",
      ink = "ink",
      left = {
       cell = "triL",
       at = { 509, 68 },
      },
      right = {
       cell = "triR",
       at = { 525, 68 },
      },
     },
    },
    texts = {
     {
      id = "status",
      rect = { 248, 101, 380, 18 },
      size = 14,
      ink = "lcdInk",
      align = "l",
     },
     {
      id = "trip",
      follow = "status",
      gap = 11,
      size = 14,
      ink = "lcdInk",
      align = "l",
     },
     {
      id = "cap",
      rect = { 232, 121, 88, 18 },
      size = 14,
      ink = "lcdInk",
      labelInk = "lcdInkDim",
      gap = 4,
      align = "l",
     },
     {
      id = "time",
      rect = { 370, 121, 100, 18 },
      size = 14,
      ink = "lcdInk",
      labelInk = "lcdInkDim",
      gap = 4,
      align = "c",
     },
     {
      id = "eta",
      rect = { 520, 121, 108, 18 },
      size = 14,
      ink = "lcdInk",
      labelInk = "lcdInkDim",
      gap = 4,
      align = "r",
     },
     {
      id = "tag",
      rect = { 642, 65, 40, 20 },
      size = 14,
      ink = "keyInk",
      alpha = 1,
      align = "r",
     },
    },
    volume = {
     rect = { 870, 100, 72, 34 },
     track = { 872, 115, 68, 4 },
     x0 = 870,
     x1 = 942,
     fillInk = "lamp",
     mutedInk = "lampBg",
     knob = {
      cell = "knob",
      ax = 8,
      y = 104,
     },
    },
   },
   fold = {
    faces = {
     kmh = {
      cell = "face_kmh",
      at = { 222, 35 },
     },
     mph = {
      cell = "face_mph",
      at = { 222, 35 },
     },
    },
    lamps = {
     {
      id = "engine",
      rect = { 423, 11, 18, 18 },
      cell = "wl_engine",
      on = "danger",
      off = "inkDim",
      offAlpha = 0.26,
     },
     {
      id = "batt",
      rect = { 455, 11, 18, 18 },
      cell = "wl_batt",
      on = "warn",
      off = "inkDim",
      offAlpha = 0.26,
     },
     {
      id = "door",
      rect = { 487, 11, 18, 18 },
      cell = "wl_door",
      on = "warn",
      off = "inkDim",
      offAlpha = 0.26,
     },
     {
      id = "bulb",
      rect = { 519, 11, 18, 18 },
      cell = "wl_bulb",
      on = "warn",
      off = "inkDim",
      offAlpha = 0.26,
     },
     {
      id = "fuel",
      rect = { 551, 11, 18, 18 },
      cell = "wl_fuel",
      on = "warn",
      off = "inkDim",
      offAlpha = 0.26,
     },
    },
    needles = {
     {
      id = "fuel",
      pivot = { 529, 86 },
      len = 33,
      tail = 4,
      base = 2.8,
      a0 = -52,
      a1 = 52,
      max = 1,
      quad = {
       w = 4.48,
       u0 = -5.233,
       u1 = 34.233,
      },
      tex = "needle",
      edge = "needleEdge",
      ink = "needle",
      shadow = { 1.1, 1.4, 0.38 },
     },
     {
      id = "bat",
      pivot = { 603, 86 },
      len = 31,
      tail = 4,
      base = 2.8,
      a0 = -46,
      a1 = 46,
      max = 1,
      quad = {
       w = 4.48,
       u0 = -5.167,
       u1 = 32.167,
      },
      tex = "needle",
      edge = "needleEdge",
      ink = "needle",
      shadow = { 1.1, 1.4, 0.38 },
     },
    },
    sliders = {
     {
      id = "spd",
      cell = "lnSpd",
      x0 = 238,
      x1 = 438,
      y = 41,
      ax = 4,
      max = {
       kmh = 120,
       mph = 80,
      },
     },
     {
      id = "rpm",
      cell = "lnRpm",
      x0 = 238,
      x1 = 438,
      y = 72,
      ax = 4,
      max = 7,
     },
     {
      id = "cap",
      cell = "capTri",
      x0 = 238,
      x1 = 438,
      y = 38,
      ax = 5,
      max = {
       kmh = 120,
       mph = 80,
      },
     },
    },
    hubs = {
     {
      cell = "hub",
      pivot = { 529, 86 },
     },
     {
      cell = "hub",
      pivot = { 603, 86 },
     },
    },
    gears = {
     rect = { 230, 11, 176, 18 },
     pitch = 16,
     order = { "P", "R", "N", "1", "2", "3", "4", "5", "6", "7", "8" },
     dim = {
      P = "gd_P",
      R = "gd_R",
      N = "gd_N",
      ["1"] = "gd_1",
      ["2"] = "gd_2",
      ["3"] = "gd_3",
      ["4"] = "gd_4",
      ["5"] = "gd_5",
      ["6"] = "gd_6",
      ["7"] = "gd_7",
      ["8"] = "gd_8",
     },
     cur = {
      P = "gc_P",
      R = "gc_R",
      N = "gc_N",
      ["1"] = "gc_1",
      ["2"] = "gc_2",
      ["3"] = "gc_3",
      ["4"] = "gc_4",
      ["5"] = "gc_5",
      ["6"] = "gc_6",
      ["7"] = "gc_7",
      ["8"] = "gc_8",
     },
     frame = "gFrame",
     dimInk = "inkDim",
     dimAlpha = 0.65,
     curInk = "lamp",
    },
    cruise = {
     rect = { 586, 11, 44, 18 },
     icon = {
      cell = "ccIcon",
      rect = { 590, 12, 15, 15 },
     },
     text = {
      rect = { 608, 12, 18, 16 },
      size = 14,
     },
     on = "lamp",
     off = "keyInk",
     offAlpha = 0.48,
     frameOn = true,
    },
    size = { 648, 148 },
    base = {
     {
      cell = "shellL",
      at = { 0, 0 },
     },
     {
      cell = "foldLcd",
      at = { 222, 98 },
     },
     {
      cell = "foldEdge",
      at = { 638, 0 },
     },
    },
    targets = {
     {
      id = "key",
      rect = { 18, 14, 84, 58 },
      states = {
       ON = {
        cell = "ign_ON",
        at = { 18, 14 },
       },
       OFF = {
        cell = "ign_OFF",
        at = { 18, 14 },
       },
       EMPTY = {
        cell = "ign_EMPTY",
        at = { 18, 14 },
       },
       WIRE = {
        cell = "ign_WIRE",
        at = { 18, 14 },
       },
      },
      tip = true,
     },
     {
      id = "eng",
      rect = { 114, 14, 92, 58 },
      states = {
       ON = {
        cell = "tog_on",
        at = { 114, 14 },
       },
       OFF = {
        cell = "tog_off",
        at = { 114, 14 },
       },
      },
     },
     {
      id = "door",
      rect = { 19, 101, 34, 34 },
      down = {
       cell = "dn_door",
       at = { 17, 101 },
      },
      lamp = { 28, 105, 16, 3 },
      blind = {
       cell = "bl_door",
       at = { 19, 101 },
      },
     },
     {
      id = "lamp",
      rect = { 57, 101, 34, 34 },
      down = {
       cell = "dn_lamp",
       at = { 55, 101 },
      },
      lamp = { 66, 105, 16, 3 },
      blind = {
       cell = "bl_lamp",
       at = { 57, 101 },
      },
     },
     {
      id = "radio",
      rect = { 95, 101, 34, 34 },
      down = {
       cell = "dn_radio",
       at = { 93, 101 },
      },
      lamp = { 104, 105, 16, 3 },
      blind = {
       cell = "bl_radio",
       at = { 95, 101 },
      },
     },
     {
      id = "heat",
      rect = { 133, 101, 34, 34 },
      down = {
       cell = "dn_heat",
       at = { 131, 101 },
      },
      lamp = { 142, 105, 16, 3 },
      blind = {
       cell = "bl_heat",
       at = { 133, 101 },
      },
     },
     {
      id = "trunk",
      rect = { 171, 101, 34, 34 },
      down = {
       cell = "dn_trunk",
       at = { 169, 101 },
      },
      lamp = { 180, 105, 16, 3 },
      blind = {
       cell = "bl_trunk",
       at = { 171, 101 },
      },
     },
     {
      id = "fold",
      rect = { 604, 103, 34, 34 },
      down = {
       cell = "dnF_fold",
       at = { 602, 103 },
      },
     },
     {
      id = "status",
      rect = { 222, 98, 376, 44 },
      tip = true,
     },
     {
      id = "fuel",
      rect = { 489, 35, 80, 60 },
      tip = true,
     },
     {
      id = "bat",
      rect = { 569, 35, 69, 60 },
      tip = true,
     },
     {
      id = "gear",
      rect = { 230, 11, 176, 18 },
      tip = true,
     },
     {
      id = "cc",
      rect = { 586, 11, 44, 18 },
      tip = true,
     },
    },
    glyphs = {
     {
      id = "status",
      rect = { 234, 116, 9, 9 },
      cells = {
       dot = "st_dot",
       ring = "st_ring",
       sq = "st_sq",
       tri = "st_tri",
      },
      ink = "lcdInk",
     },
     {
      id = "fside",
      ink = "ink",
      left = {
       cell = "triL",
       at = { 509, 68 },
      },
      right = {
       cell = "triR",
       at = { 525, 68 },
      },
     },
    },
    texts = {
     {
      id = "status",
      rect = { 250, 111, 288, 18 },
      size = 14,
      ink = "lcdInk",
      align = "l",
     },
     {
      id = "time",
      rect = { 538, 111, 48, 18 },
      size = 14,
      ink = "lcdInk",
      align = "r",
     },
    },
   },
  },
 },
}
