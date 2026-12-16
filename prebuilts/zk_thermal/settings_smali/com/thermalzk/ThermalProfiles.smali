.class public final Lcom/thermalzk/ThermalProfiles;
.super Landroid/app/Activity;


# annotations
.annotation system Ldalvik/annotation/MemberClasses;
    value = {
        Lcom/thermalzk/ThermalProfiles$AppItem;,
        Lcom/thermalzk/ThermalProfiles$AppAdapter;,
        Lcom/thermalzk/ThermalProfiles$QueryListener;,
        Lcom/thermalzk/ThermalProfiles$ItemClickListener;,
        Lcom/thermalzk/ThermalProfiles$DataLoadTask;,
        Lcom/thermalzk/ThermalProfiles$ProfileClickListener;,
        Lcom/thermalzk/ThermalProfiles$LabelComparator;,
        Lcom/thermalzk/ThermalProfiles$IconPublishTask;,
        Lcom/thermalzk/ThermalProfiles$IconLoadTask;,
        Lcom/thermalzk/ThermalProfiles$ViewHolder;,
        Lcom/thermalzk/ThermalProfiles$PublishTask;
    }
.end annotation


# static fields
.field private static final ACTIVE_VALS:[Ljava/lang/String;

.field private static final DELAY_SEARCH_MS:J = 0x96L

.field private static final ENC_TITLE:[B

.field private static final ICON_CACHE_SIZE:I = 0x96

.field private static final MODE_DEFAULT:Ljava/lang/String; = "0"

.field private static final PREF_NAME:Ljava/lang/String; = "ThermalConfig"

.field private static final PREF_SHOW_SYS:Ljava/lang/String; = "show_system"

.field private static final PROFILE_NAMES:[Ljava/lang/String;

.field private static final PROP_CFG_SET:Ljava/lang/String; = "ro.zk.thermal_config"

.field private static final VALS_1:[Ljava/lang/String;

.field private static final VALS_2:[Ljava/lang/String;

.field private static final XOR_KEY:B = 0x17t

.field private static sTitle:Ljava/lang/String;


# instance fields
.field private mAdapter:Lcom/thermalzk/ThermalProfiles$AppAdapter;

.field private final mAllApps:Ljava/util/List;
    .annotation system Ldalvik/annotation/Signature;
        value = {
            "Ljava/util/List",
            "<",
            "Lcom/thermalzk/ThermalProfiles$AppItem;",
            ">;"
        }
    .end annotation
.end field

.field private mBgSelectable:I

.field private mColorAccent:I

.field private mColorHint:I

.field private mColorOnAccent:I

.field private mColorPrimary:I

.field private mDataExec:Ljava/util/concurrent/ExecutorService;

.field private final mFilterTask:Ljava/lang/Runnable;

.field private final mIconCache:Landroid/util/LruCache;
    .annotation system Ldalvik/annotation/Signature;
        value = {
            "Landroid/util/LruCache",
            "<",
            "Ljava/lang/String;",
            "Landroid/graphics/drawable/Drawable;",
            ">;"
        }
    .end annotation
.end field

.field private mIconExec:Ljava/util/concurrent/ExecutorService;

.field private mIconSize:I

.field private mItemHeight:I

.field private volatile mLoadGen:I

.field private mPad16:I

.field private mPad8:I

.field private mPm:Landroid/content/pm/PackageManager;

.field private mPrefs:Landroid/content/SharedPreferences;

.field private mProgress:Landroid/widget/ProgressBar;

.field private mQuery:Ljava/lang/String;

.field private mShowSystem:Z

.field private final mShownApps:Ljava/util/List;
    .annotation system Ldalvik/annotation/Signature;
        value = {
            "Ljava/util/List",
            "<",
            "Lcom/thermalzk/ThermalProfiles$AppItem;",
            ">;"
        }
    .end annotation
.end field

.field private mUiHandler:Landroid/os/Handler;


# direct methods
.method static constructor <clinit>()V
    .registers 7

    const/4 v6, 0x4

    const/4 v5, 0x3

    const/4 v4, 0x2

    const/4 v3, 0x1

    const/4 v2, 0x0

    const/4 v0, 0x5

    new-array v0, v0, [Ljava/lang/String;

    const-string v1, "Default"

    aput-object v1, v0, v2

    const-string v1, "Battery"

    aput-object v1, v0, v3

    const-string v1, "Gaming"

    aput-object v1, v0, v4

    const-string v1, "Performance"

    aput-object v1, v0, v5

    const-string v1, "Ultimate"

    aput-object v1, v0, v6

    sput-object v0, Lcom/thermalzk/ThermalProfiles;->PROFILE_NAMES:[Ljava/lang/String;

    const/4 v0, 0x5

    new-array v0, v0, [Ljava/lang/String;

    const-string v1, "0"

    aput-object v1, v0, v2

    const-string v1, "700"

    aput-object v1, v0, v3

    const-string v1, "20"

    aput-object v1, v0, v4

    const-string v1, "16"

    aput-object v1, v0, v5

    const-string v1, "10"

    aput-object v1, v0, v6

    sput-object v0, Lcom/thermalzk/ThermalProfiles;->VALS_1:[Ljava/lang/String;

    const/4 v0, 0x5

    new-array v0, v0, [Ljava/lang/String;

    const-string v1, "0"

    aput-object v1, v0, v2

    const-string v1, "700"

    aput-object v1, v0, v3

    const-string v1, "19"

    aput-object v1, v0, v4

    const-string v1, "18"

    aput-object v1, v0, v5

    const-string v1, "6"

    aput-object v1, v0, v6

    sput-object v0, Lcom/thermalzk/ThermalProfiles;->VALS_2:[Ljava/lang/String;

    invoke-static {}, Lcom/thermalzk/ThermalProfiles;->initActiveVals()[Ljava/lang/String;

    move-result-object v0

    sput-object v0, Lcom/thermalzk/ThermalProfiles;->ACTIVE_VALS:[Ljava/lang/String;

    const/16 v0, 0x11

    new-array v0, v0, [B

    fill-array-data v0, :array_60

    sput-object v0, Lcom/thermalzk/ThermalProfiles;->ENC_TITLE:[B

    return-void

    :array_60
    .array-data 1
        0x4dt
        0x5ct
        0x37t
        0x47t
        0x72t
        0x65t
        0x56t
        0x67t
        0x67t
        0x37t
        0x43t
        0x7ft
        0x72t
        0x65t
        0x7at
        0x76t
        0x7bt
    .end array-data
.end method

.method public constructor <init>()V
    .registers 3

    invoke-direct {p0}, Landroid/app/Activity;-><init>()V

    const-string v0, ""

    iput-object v0, p0, Lcom/thermalzk/ThermalProfiles;->mQuery:Ljava/lang/String;

    new-instance v0, Ljava/util/ArrayList;

    invoke-direct {v0}, Ljava/util/ArrayList;-><init>()V

    iput-object v0, p0, Lcom/thermalzk/ThermalProfiles;->mAllApps:Ljava/util/List;

    new-instance v0, Ljava/util/ArrayList;

    invoke-direct {v0}, Ljava/util/ArrayList;-><init>()V

    iput-object v0, p0, Lcom/thermalzk/ThermalProfiles;->mShownApps:Ljava/util/List;

    new-instance v0, Lcom/thermalzk/ThermalProfiles$1;

    const/16 v1, 0x96

    invoke-direct {v0, p0, v1}, Lcom/thermalzk/ThermalProfiles$1;-><init>(Lcom/thermalzk/ThermalProfiles;I)V

    iput-object v0, p0, Lcom/thermalzk/ThermalProfiles;->mIconCache:Landroid/util/LruCache;

    new-instance v0, Lcom/thermalzk/ThermalProfiles$2;

    invoke-direct {v0, p0}, Lcom/thermalzk/ThermalProfiles$2;-><init>(Lcom/thermalzk/ThermalProfiles;)V

    iput-object v0, p0, Lcom/thermalzk/ThermalProfiles;->mFilterTask:Ljava/lang/Runnable;

    return-void
.end method

.method static synthetic access$000(Lcom/thermalzk/ThermalProfiles;)V
    .registers 1

    invoke-direct {p0}, Lcom/thermalzk/ThermalProfiles;->applyFilter()V

    return-void
.end method

.method static synthetic access$1000(Lcom/thermalzk/ThermalProfiles;)I
    .registers 2

    iget v0, p0, Lcom/thermalzk/ThermalProfiles;->mLoadGen:I

    return v0
.end method

.method static synthetic access$1100(Lcom/thermalzk/ThermalProfiles;)Ljava/util/List;
    .registers 2

    iget-object v0, p0, Lcom/thermalzk/ThermalProfiles;->mAllApps:Ljava/util/List;

    return-object v0
.end method

.method static synthetic access$1200(Lcom/thermalzk/ThermalProfiles;)Landroid/widget/ProgressBar;
    .registers 2

    iget-object v0, p0, Lcom/thermalzk/ThermalProfiles;->mProgress:Landroid/widget/ProgressBar;

    return-object v0
.end method

.method static synthetic access$1300()[Ljava/lang/String;
    .registers 1

    sget-object v0, Lcom/thermalzk/ThermalProfiles;->ACTIVE_VALS:[Ljava/lang/String;

    return-object v0
.end method

.method static synthetic access$1400(Lcom/thermalzk/ThermalProfiles;)Lcom/thermalzk/ThermalProfiles$AppAdapter;
    .registers 2

    iget-object v0, p0, Lcom/thermalzk/ThermalProfiles;->mAdapter:Lcom/thermalzk/ThermalProfiles$AppAdapter;

    return-object v0
.end method

.method static synthetic access$1500(Lcom/thermalzk/ThermalProfiles;)Ljava/util/List;
    .registers 2

    iget-object v0, p0, Lcom/thermalzk/ThermalProfiles;->mShownApps:Ljava/util/List;

    return-object v0
.end method

.method static synthetic access$1700(Lcom/thermalzk/ThermalProfiles;)I
    .registers 2

    iget v0, p0, Lcom/thermalzk/ThermalProfiles;->mPad16:I

    return v0
.end method

.method static synthetic access$1800(Lcom/thermalzk/ThermalProfiles;)I
    .registers 2

    iget v0, p0, Lcom/thermalzk/ThermalProfiles;->mItemHeight:I

    return v0
.end method

.method static synthetic access$1900(Lcom/thermalzk/ThermalProfiles;)I
    .registers 2

    iget v0, p0, Lcom/thermalzk/ThermalProfiles;->mBgSelectable:I

    return v0
.end method

.method static synthetic access$2000(Lcom/thermalzk/ThermalProfiles;)I
    .registers 2

    iget v0, p0, Lcom/thermalzk/ThermalProfiles;->mIconSize:I

    return v0
.end method

.method static synthetic access$2100(Lcom/thermalzk/ThermalProfiles;)I
    .registers 2

    iget v0, p0, Lcom/thermalzk/ThermalProfiles;->mColorPrimary:I

    return v0
.end method

.method static synthetic access$2200(Lcom/thermalzk/ThermalProfiles;)Landroid/util/LruCache;
    .registers 2

    iget-object v0, p0, Lcom/thermalzk/ThermalProfiles;->mIconCache:Landroid/util/LruCache;

    return-object v0
.end method

.method static synthetic access$2300(Lcom/thermalzk/ThermalProfiles;)Ljava/util/concurrent/ExecutorService;
    .registers 2

    iget-object v0, p0, Lcom/thermalzk/ThermalProfiles;->mIconExec:Ljava/util/concurrent/ExecutorService;

    return-object v0
.end method

.method static synthetic access$2402(Lcom/thermalzk/ThermalProfiles;Ljava/lang/String;)Ljava/lang/String;
    .registers 2

    iput-object p1, p0, Lcom/thermalzk/ThermalProfiles;->mQuery:Ljava/lang/String;

    return-object p1
.end method

.method static synthetic access$2500(Lcom/thermalzk/ThermalProfiles;)Ljava/lang/Runnable;
    .registers 2

    iget-object v0, p0, Lcom/thermalzk/ThermalProfiles;->mFilterTask:Ljava/lang/Runnable;

    return-object v0
.end method

.method static synthetic access$2600(Lcom/thermalzk/ThermalProfiles;Lcom/thermalzk/ThermalProfiles$AppItem;)V
    .registers 2

    invoke-direct {p0, p1}, Lcom/thermalzk/ThermalProfiles;->showProfileDialog(Lcom/thermalzk/ThermalProfiles$AppItem;)V

    return-void
.end method

.method static synthetic access$400(Lcom/thermalzk/ThermalProfiles;)Landroid/content/pm/PackageManager;
    .registers 2

    iget-object v0, p0, Lcom/thermalzk/ThermalProfiles;->mPm:Landroid/content/pm/PackageManager;

    return-object v0
.end method

.method static synthetic access$500(Lcom/thermalzk/ThermalProfiles;)Landroid/content/SharedPreferences;
    .registers 2

    iget-object v0, p0, Lcom/thermalzk/ThermalProfiles;->mPrefs:Landroid/content/SharedPreferences;

    return-object v0
.end method

.method static synthetic access$600(Lcom/thermalzk/ThermalProfiles;)Z
    .registers 2

    iget-boolean v0, p0, Lcom/thermalzk/ThermalProfiles;->mShowSystem:Z

    return v0
.end method

.method static synthetic access$700(Lcom/thermalzk/ThermalProfiles;Lcom/thermalzk/ThermalProfiles$AppItem;)V
    .registers 2

    invoke-direct {p0, p1}, Lcom/thermalzk/ThermalProfiles;->computeDisplay(Lcom/thermalzk/ThermalProfiles$AppItem;)V

    return-void
.end method

.method static synthetic access$900(Lcom/thermalzk/ThermalProfiles;)Landroid/os/Handler;
    .registers 2

    iget-object v0, p0, Lcom/thermalzk/ThermalProfiles;->mUiHandler:Landroid/os/Handler;

    return-object v0
.end method

.method private applyFilter()V
    .registers 5

    iget-object v0, p0, Lcom/thermalzk/ThermalProfiles;->mShownApps:Ljava/util/List;

    invoke-interface {v0}, Ljava/util/List;->clear()V

    iget-object v0, p0, Lcom/thermalzk/ThermalProfiles;->mQuery:Ljava/lang/String;

    invoke-virtual {v0}, Ljava/lang/String;->isEmpty()Z

    move-result v0

    if-eqz v0, :cond_1a

    iget-object v0, p0, Lcom/thermalzk/ThermalProfiles;->mShownApps:Ljava/util/List;

    iget-object v1, p0, Lcom/thermalzk/ThermalProfiles;->mAllApps:Ljava/util/List;

    invoke-interface {v0, v1}, Ljava/util/List;->addAll(Ljava/util/Collection;)Z

    :cond_14
    iget-object v0, p0, Lcom/thermalzk/ThermalProfiles;->mAdapter:Lcom/thermalzk/ThermalProfiles$AppAdapter;

    invoke-virtual {v0}, Lcom/thermalzk/ThermalProfiles$AppAdapter;->notifyDataSetChanged()V

    return-void

    :cond_1a
    const/4 v0, 0x0

    move v1, v0

    :goto_1c
    iget-object v0, p0, Lcom/thermalzk/ThermalProfiles;->mAllApps:Ljava/util/List;

    invoke-interface {v0}, Ljava/util/List;->size()I

    move-result v0

    if-ge v1, v0, :cond_14

    iget-object v0, p0, Lcom/thermalzk/ThermalProfiles;->mAllApps:Ljava/util/List;

    invoke-interface {v0, v1}, Ljava/util/List;->get(I)Ljava/lang/Object;

    move-result-object v0

    check-cast v0, Lcom/thermalzk/ThermalProfiles$AppItem;

    iget-object v2, v0, Lcom/thermalzk/ThermalProfiles$AppItem;->labelLower:Ljava/lang/String;

    iget-object v3, p0, Lcom/thermalzk/ThermalProfiles;->mQuery:Ljava/lang/String;

    invoke-virtual {v2, v3}, Ljava/lang/String;->contains(Ljava/lang/CharSequence;)Z

    move-result v2

    if-nez v2, :cond_40

    iget-object v2, v0, Lcom/thermalzk/ThermalProfiles$AppItem;->pkg:Ljava/lang/String;

    iget-object v3, p0, Lcom/thermalzk/ThermalProfiles;->mQuery:Ljava/lang/String;

    invoke-virtual {v2, v3}, Ljava/lang/String;->contains(Ljava/lang/CharSequence;)Z

    move-result v2

    if-eqz v2, :cond_45

    :cond_40
    iget-object v2, p0, Lcom/thermalzk/ThermalProfiles;->mShownApps:Ljava/util/List;

    invoke-interface {v2, v0}, Ljava/util/List;->add(Ljava/lang/Object;)Z

    :cond_45
    add-int/lit8 v0, v1, 0x1

    move v1, v0

    goto :goto_1c
.end method

.method private buildUI()V
    .registers 8

    const/4 v6, -0x1

    const/4 v5, 0x0

    const/4 v4, 0x1

    invoke-virtual {p0}, Lcom/thermalzk/ThermalProfiles;->getActionBar()Landroid/app/ActionBar;

    move-result-object v0

    if-eqz v0, :cond_13

    invoke-virtual {v0, v4}, Landroid/app/ActionBar;->setDisplayHomeAsUpEnabled(Z)V

    invoke-static {}, Lcom/thermalzk/ThermalProfiles;->getTitleOut()Ljava/lang/String;

    move-result-object v1

    invoke-virtual {v0, v1}, Landroid/app/ActionBar;->setTitle(Ljava/lang/CharSequence;)V

    :cond_13
    new-instance v0, Landroid/widget/LinearLayout;

    invoke-direct {v0, p0}, Landroid/widget/LinearLayout;-><init>(Landroid/content/Context;)V

    invoke-virtual {v0, v4}, Landroid/widget/LinearLayout;->setOrientation(I)V

    invoke-virtual {v0, v4}, Landroid/widget/LinearLayout;->setFitsSystemWindows(Z)V

    new-instance v1, Landroid/widget/ProgressBar;

    const v2, 0x1010078

    invoke-direct {v1, p0, v5, v2}, Landroid/widget/ProgressBar;-><init>(Landroid/content/Context;Landroid/util/AttributeSet;I)V

    iput-object v1, p0, Lcom/thermalzk/ThermalProfiles;->mProgress:Landroid/widget/ProgressBar;

    iget-object v1, p0, Lcom/thermalzk/ThermalProfiles;->mProgress:Landroid/widget/ProgressBar;

    invoke-virtual {v1, v4}, Landroid/widget/ProgressBar;->setIndeterminate(Z)V

    iget-object v1, p0, Lcom/thermalzk/ThermalProfiles;->mProgress:Landroid/widget/ProgressBar;

    new-instance v2, Landroid/widget/LinearLayout$LayoutParams;

    iget v3, p0, Lcom/thermalzk/ThermalProfiles;->mPad8:I

    invoke-direct {v2, v6, v3}, Landroid/widget/LinearLayout$LayoutParams;-><init>(II)V

    invoke-virtual {v0, v1, v2}, Landroid/widget/LinearLayout;->addView(Landroid/view/View;Landroid/view/ViewGroup$LayoutParams;)V

    new-instance v1, Landroid/widget/ListView;

    invoke-direct {v1, p0}, Landroid/widget/ListView;-><init>(Landroid/content/Context;)V

    new-instance v2, Landroid/graphics/drawable/ColorDrawable;

    const v3, 0x1a808080

    invoke-direct {v2, v3}, Landroid/graphics/drawable/ColorDrawable;-><init>(I)V

    invoke-virtual {v1, v2}, Landroid/widget/ListView;->setDivider(Landroid/graphics/drawable/Drawable;)V

    invoke-virtual {v1, v4}, Landroid/widget/ListView;->setDividerHeight(I)V

    invoke-virtual {v1, v4}, Landroid/widget/ListView;->setFastScrollEnabled(Z)V

    new-instance v2, Lcom/thermalzk/ThermalProfiles$AppAdapter;

    invoke-direct {v2, p0, v5}, Lcom/thermalzk/ThermalProfiles$AppAdapter;-><init>(Lcom/thermalzk/ThermalProfiles;Lcom/thermalzk/ThermalProfiles$1;)V

    iput-object v2, p0, Lcom/thermalzk/ThermalProfiles;->mAdapter:Lcom/thermalzk/ThermalProfiles$AppAdapter;

    iget-object v2, p0, Lcom/thermalzk/ThermalProfiles;->mAdapter:Lcom/thermalzk/ThermalProfiles$AppAdapter;

    invoke-virtual {v1, v2}, Landroid/widget/ListView;->setAdapter(Landroid/widget/ListAdapter;)V

    new-instance v2, Lcom/thermalzk/ThermalProfiles$ItemClickListener;

    invoke-direct {v2, p0, v5}, Lcom/thermalzk/ThermalProfiles$ItemClickListener;-><init>(Lcom/thermalzk/ThermalProfiles;Lcom/thermalzk/ThermalProfiles$1;)V

    invoke-virtual {v1, v2}, Landroid/widget/ListView;->setOnItemClickListener(Landroid/widget/AdapterView$OnItemClickListener;)V

    new-instance v2, Landroid/widget/LinearLayout$LayoutParams;

    const/4 v3, 0x0

    const/high16 v4, 0x3f800000  # 1.0f

    invoke-direct {v2, v6, v3, v4}, Landroid/widget/LinearLayout$LayoutParams;-><init>(IIF)V

    invoke-virtual {v0, v1, v2}, Landroid/widget/LinearLayout;->addView(Landroid/view/View;Landroid/view/ViewGroup$LayoutParams;)V

    invoke-virtual {p0, v0}, Lcom/thermalzk/ThermalProfiles;->setContentView(Landroid/view/View;)V

    return-void
.end method

.method private computeDisplay(Lcom/thermalzk/ThermalProfiles$AppItem;)V
    .registers 6

    const/4 v0, 0x0

    const-string v1, "0"

    iget-object v2, p1, Lcom/thermalzk/ThermalProfiles$AppItem;->mode:Ljava/lang/String;

    invoke-virtual {v1, v2}, Ljava/lang/String;->equals(Ljava/lang/Object;)Z

    move-result v1

    if-eqz v1, :cond_16

    sget-object v1, Lcom/thermalzk/ThermalProfiles;->PROFILE_NAMES:[Ljava/lang/String;

    aget-object v0, v1, v0

    iput-object v0, p1, Lcom/thermalzk/ThermalProfiles$AppItem;->modeLabel:Ljava/lang/String;

    iget v0, p0, Lcom/thermalzk/ThermalProfiles;->mColorHint:I

    iput v0, p1, Lcom/thermalzk/ThermalProfiles$AppItem;->modeColor:I

    :goto_15
    return-void

    :cond_16
    iget-object v1, p1, Lcom/thermalzk/ThermalProfiles$AppItem;->mode:Ljava/lang/String;

    :goto_18
    sget-object v2, Lcom/thermalzk/ThermalProfiles;->ACTIVE_VALS:[Ljava/lang/String;

    array-length v2, v2

    if-ge v0, v2, :cond_37

    sget-object v2, Lcom/thermalzk/ThermalProfiles;->ACTIVE_VALS:[Ljava/lang/String;

    aget-object v2, v2, v0

    iget-object v3, p1, Lcom/thermalzk/ThermalProfiles$AppItem;->mode:Ljava/lang/String;

    invoke-virtual {v2, v3}, Ljava/lang/String;->equals(Ljava/lang/Object;)Z

    move-result v2

    if-eqz v2, :cond_34

    sget-object v1, Lcom/thermalzk/ThermalProfiles;->PROFILE_NAMES:[Ljava/lang/String;

    aget-object v0, v1, v0

    :goto_2d
    iput-object v0, p1, Lcom/thermalzk/ThermalProfiles$AppItem;->modeLabel:Ljava/lang/String;

    iget v0, p0, Lcom/thermalzk/ThermalProfiles;->mColorAccent:I

    iput v0, p1, Lcom/thermalzk/ThermalProfiles$AppItem;->modeColor:I

    goto :goto_15

    :cond_34
    add-int/lit8 v0, v0, 0x1

    goto :goto_18

    :cond_37
    move-object v0, v1

    goto :goto_2d
.end method

.method private static getTitleOut()Ljava/lang/String;
    .registers 3

    sget-object v0, Lcom/thermalzk/ThermalProfiles;->sTitle:Ljava/lang/String;

    if-nez v0, :cond_24

    sget-object v0, Lcom/thermalzk/ThermalProfiles;->ENC_TITLE:[B

    array-length v0, v0

    new-array v1, v0, [B

    const/4 v0, 0x0

    :goto_a
    sget-object v2, Lcom/thermalzk/ThermalProfiles;->ENC_TITLE:[B

    array-length v2, v2

    if-ge v0, v2, :cond_1b

    sget-object v2, Lcom/thermalzk/ThermalProfiles;->ENC_TITLE:[B

    aget-byte v2, v2, v0

    xor-int/lit8 v2, v2, 0x17

    int-to-byte v2, v2

    aput-byte v2, v1, v0

    add-int/lit8 v0, v0, 0x1

    goto :goto_a

    :cond_1b
    new-instance v0, Ljava/lang/String;

    sget-object v2, Ljava/nio/charset/StandardCharsets;->UTF_8:Ljava/nio/charset/Charset;

    invoke-direct {v0, v1, v2}, Ljava/lang/String;-><init>([BLjava/nio/charset/Charset;)V

    sput-object v0, Lcom/thermalzk/ThermalProfiles;->sTitle:Ljava/lang/String;

    :cond_24
    sget-object v0, Lcom/thermalzk/ThermalProfiles;->sTitle:Ljava/lang/String;

    return-object v0
.end method

.method private static initActiveVals()[Ljava/lang/String;
    .registers 2

    :try_start_0
    const-string v0, "ro.zk.thermal_config"

    const/4 v1, 0x1

    invoke-static {v0, v1}, Landroid/os/SystemProperties;->getInt(Ljava/lang/String;I)I

    move-result v0

    const/4 v1, 0x2

    if-ne v0, v1, :cond_d

    sget-object v0, Lcom/thermalzk/ThermalProfiles;->VALS_2:[Ljava/lang/String;

    :goto_c
    return-object v0

    :cond_d
    sget-object v0, Lcom/thermalzk/ThermalProfiles;->VALS_1:[Ljava/lang/String;
    :try_end_f
    .catch Ljava/lang/Exception; {:try_start_0 .. :try_end_f} :catch_10

    goto :goto_c

    :catch_10
    move-exception v0

    sget-object v0, Lcom/thermalzk/ThermalProfiles;->VALS_1:[Ljava/lang/String;

    goto :goto_c
.end method

.method private loadApps()V
    .registers 4

    iget v0, p0, Lcom/thermalzk/ThermalProfiles;->mLoadGen:I

    add-int/lit8 v0, v0, 0x1

    iput v0, p0, Lcom/thermalzk/ThermalProfiles;->mLoadGen:I

    iget-object v1, p0, Lcom/thermalzk/ThermalProfiles;->mProgress:Landroid/widget/ProgressBar;

    const/4 v2, 0x0

    invoke-virtual {v1, v2}, Landroid/widget/ProgressBar;->setVisibility(I)V

    iget-object v1, p0, Lcom/thermalzk/ThermalProfiles;->mDataExec:Ljava/util/concurrent/ExecutorService;

    new-instance v2, Lcom/thermalzk/ThermalProfiles$DataLoadTask;

    invoke-direct {v2, p0, v0}, Lcom/thermalzk/ThermalProfiles$DataLoadTask;-><init>(Lcom/thermalzk/ThermalProfiles;I)V

    invoke-interface {v1, v2}, Ljava/util/concurrent/ExecutorService;->execute(Ljava/lang/Runnable;)V

    return-void
.end method

.method private resolveTheme()V
    .registers 6

    const/4 v4, 0x0

    invoke-virtual {p0}, Lcom/thermalzk/ThermalProfiles;->getResources()Landroid/content/res/Resources;

    move-result-object v0

    invoke-virtual {v0}, Landroid/content/res/Resources;->getDisplayMetrics()Landroid/util/DisplayMetrics;

    move-result-object v0

    iget v0, v0, Landroid/util/DisplayMetrics;->density:F

    const/high16 v1, 0x42200000  # 40.0f

    mul-float/2addr v1, v0

    float-to-int v1, v1

    iput v1, p0, Lcom/thermalzk/ThermalProfiles;->mIconSize:I

    const/high16 v1, 0x41800000  # 16.0f

    mul-float/2addr v1, v0

    float-to-int v1, v1

    iput v1, p0, Lcom/thermalzk/ThermalProfiles;->mPad16:I

    const/high16 v1, 0x41000000  # 8.0f

    mul-float/2addr v1, v0

    float-to-int v1, v1

    iput v1, p0, Lcom/thermalzk/ThermalProfiles;->mPad8:I

    const/4 v1, 0x6

    new-array v1, v1, [I

    fill-array-data v1, :array_64

    invoke-virtual {p0, v1}, Lcom/thermalzk/ThermalProfiles;->obtainStyledAttributes([I)Landroid/content/res/TypedArray;

    move-result-object v1

    const/high16 v2, -0x1000000

    invoke-virtual {v1, v4, v2}, Landroid/content/res/TypedArray;->getColor(II)I

    move-result v2

    iput v2, p0, Lcom/thermalzk/ThermalProfiles;->mColorPrimary:I

    const/4 v2, 0x1

    const v3, -0x777778

    invoke-virtual {v1, v2, v3}, Landroid/content/res/TypedArray;->getColor(II)I

    move-result v2

    iput v2, p0, Lcom/thermalzk/ThermalProfiles;->mColorHint:I

    const/4 v2, 0x2

    const v3, -0xff7701

    invoke-virtual {v1, v2, v3}, Landroid/content/res/TypedArray;->getColor(II)I

    move-result v2

    iput v2, p0, Lcom/thermalzk/ThermalProfiles;->mColorAccent:I

    const/4 v2, 0x3

    const v3, -0xaaaaab

    invoke-virtual {v1, v2, v3}, Landroid/content/res/TypedArray;->getColor(II)I

    move-result v2

    iput v2, p0, Lcom/thermalzk/ThermalProfiles;->mColorOnAccent:I

    const/4 v2, 0x4

    invoke-virtual {v1, v2, v4}, Landroid/content/res/TypedArray;->getResourceId(II)I

    move-result v2

    iput v2, p0, Lcom/thermalzk/ThermalProfiles;->mBgSelectable:I

    const/4 v2, 0x5

    const/high16 v3, 0x42800000  # 64.0f

    mul-float/2addr v0, v3

    float-to-int v0, v0

    invoke-virtual {v1, v2, v0}, Landroid/content/res/TypedArray;->getDimensionPixelSize(II)I

    move-result v0

    iput v0, p0, Lcom/thermalzk/ThermalProfiles;->mItemHeight:I

    invoke-virtual {v1}, Landroid/content/res/TypedArray;->recycle()V

    return-void

    nop

    :array_64
    .array-data 4
        0x1010036
        0x1010038
        0x1010435
        0x101042c
        0x101030e
        0x101004d
    .end array-data
.end method

.method private showProfileDialog(Lcom/thermalzk/ThermalProfiles$AppItem;)V
    .registers 5

    new-instance v0, Landroid/app/AlertDialog$Builder;

    invoke-direct {v0, p0}, Landroid/app/AlertDialog$Builder;-><init>(Landroid/content/Context;)V

    iget-object v1, p1, Lcom/thermalzk/ThermalProfiles$AppItem;->label:Ljava/lang/String;

    invoke-virtual {v0, v1}, Landroid/app/AlertDialog$Builder;->setTitle(Ljava/lang/CharSequence;)Landroid/app/AlertDialog$Builder;

    move-result-object v0

    sget-object v1, Lcom/thermalzk/ThermalProfiles;->PROFILE_NAMES:[Ljava/lang/String;

    new-instance v2, Lcom/thermalzk/ThermalProfiles$ProfileClickListener;

    invoke-direct {v2, p0, p1}, Lcom/thermalzk/ThermalProfiles$ProfileClickListener;-><init>(Lcom/thermalzk/ThermalProfiles;Lcom/thermalzk/ThermalProfiles$AppItem;)V

    invoke-virtual {v0, v1, v2}, Landroid/app/AlertDialog$Builder;->setItems([Ljava/lang/CharSequence;Landroid/content/DialogInterface$OnClickListener;)Landroid/app/AlertDialog$Builder;

    move-result-object v0

    invoke-virtual {v0}, Landroid/app/AlertDialog$Builder;->show()Landroid/app/AlertDialog;

    return-void
.end method


# virtual methods
.method protected onCreate(Landroid/os/Bundle;)V
    .registers 5

    const/4 v2, 0x0

    invoke-super {p0, p1}, Landroid/app/Activity;->onCreate(Landroid/os/Bundle;)V

    invoke-virtual {p0}, Lcom/thermalzk/ThermalProfiles;->getPackageManager()Landroid/content/pm/PackageManager;

    move-result-object v0

    iput-object v0, p0, Lcom/thermalzk/ThermalProfiles;->mPm:Landroid/content/pm/PackageManager;

    const-string v0, "ThermalConfig"

    invoke-virtual {p0, v0, v2}, Lcom/thermalzk/ThermalProfiles;->getSharedPreferences(Ljava/lang/String;I)Landroid/content/SharedPreferences;

    move-result-object v0

    iput-object v0, p0, Lcom/thermalzk/ThermalProfiles;->mPrefs:Landroid/content/SharedPreferences;

    iget-object v0, p0, Lcom/thermalzk/ThermalProfiles;->mPrefs:Landroid/content/SharedPreferences;

    const-string v1, "show_system"

    invoke-interface {v0, v1, v2}, Landroid/content/SharedPreferences;->getBoolean(Ljava/lang/String;Z)Z

    move-result v0

    iput-boolean v0, p0, Lcom/thermalzk/ThermalProfiles;->mShowSystem:Z

    new-instance v0, Landroid/os/Handler;

    invoke-static {}, Landroid/os/Looper;->getMainLooper()Landroid/os/Looper;

    move-result-object v1

    invoke-direct {v0, v1}, Landroid/os/Handler;-><init>(Landroid/os/Looper;)V

    iput-object v0, p0, Lcom/thermalzk/ThermalProfiles;->mUiHandler:Landroid/os/Handler;

    invoke-static {}, Ljava/util/concurrent/Executors;->newSingleThreadExecutor()Ljava/util/concurrent/ExecutorService;

    move-result-object v0

    iput-object v0, p0, Lcom/thermalzk/ThermalProfiles;->mDataExec:Ljava/util/concurrent/ExecutorService;

    invoke-static {}, Ljava/util/concurrent/Executors;->newCachedThreadPool()Ljava/util/concurrent/ExecutorService;

    move-result-object v0

    iput-object v0, p0, Lcom/thermalzk/ThermalProfiles;->mIconExec:Ljava/util/concurrent/ExecutorService;

    invoke-direct {p0}, Lcom/thermalzk/ThermalProfiles;->resolveTheme()V

    invoke-direct {p0}, Lcom/thermalzk/ThermalProfiles;->buildUI()V

    invoke-direct {p0}, Lcom/thermalzk/ThermalProfiles;->loadApps()V

    return-void
.end method

.method public onCreateOptionsMenu(Landroid/view/Menu;)Z
    .registers 8

    const/4 v5, 0x1

    const/4 v4, 0x0

    const-string v0, "Search"

    invoke-interface {p1, v4, v5, v4, v0}, Landroid/view/Menu;->add(IIILjava/lang/CharSequence;)Landroid/view/MenuItem;

    move-result-object v0

    const v1, 0x108004f

    invoke-interface {v0, v1}, Landroid/view/MenuItem;->setIcon(I)Landroid/view/MenuItem;

    const/16 v1, 0x9

    invoke-interface {v0, v1}, Landroid/view/MenuItem;->setShowAsAction(I)V

    new-instance v1, Landroid/widget/SearchView;

    invoke-direct {v1, p0}, Landroid/widget/SearchView;-><init>(Landroid/content/Context;)V

    new-instance v2, Lcom/thermalzk/ThermalProfiles$QueryListener;

    const/4 v3, 0x0

    invoke-direct {v2, p0, v3}, Lcom/thermalzk/ThermalProfiles$QueryListener;-><init>(Lcom/thermalzk/ThermalProfiles;Lcom/thermalzk/ThermalProfiles$1;)V

    invoke-virtual {v1, v2}, Landroid/widget/SearchView;->setOnQueryTextListener(Landroid/widget/SearchView$OnQueryTextListener;)V

    invoke-interface {v0, v1}, Landroid/view/MenuItem;->setActionView(Landroid/view/View;)Landroid/view/MenuItem;

    const/4 v0, 0x2

    const-string v1, "System Apps"

    invoke-interface {p1, v4, v0, v5, v1}, Landroid/view/Menu;->add(IIILjava/lang/CharSequence;)Landroid/view/MenuItem;

    move-result-object v0

    invoke-interface {v0, v5}, Landroid/view/MenuItem;->setCheckable(Z)Landroid/view/MenuItem;

    iget-boolean v1, p0, Lcom/thermalzk/ThermalProfiles;->mShowSystem:Z

    invoke-interface {v0, v1}, Landroid/view/MenuItem;->setChecked(Z)Landroid/view/MenuItem;

    invoke-interface {v0, v4}, Landroid/view/MenuItem;->setShowAsAction(I)V

    return v5
.end method

.method protected onDestroy()V
    .registers 3

    invoke-super {p0}, Landroid/app/Activity;->onDestroy()V

    iget-object v0, p0, Lcom/thermalzk/ThermalProfiles;->mUiHandler:Landroid/os/Handler;

    const/4 v1, 0x0

    invoke-virtual {v0, v1}, Landroid/os/Handler;->removeCallbacksAndMessages(Ljava/lang/Object;)V

    iget-object v0, p0, Lcom/thermalzk/ThermalProfiles;->mDataExec:Ljava/util/concurrent/ExecutorService;

    if-eqz v0, :cond_12

    iget-object v0, p0, Lcom/thermalzk/ThermalProfiles;->mDataExec:Ljava/util/concurrent/ExecutorService;

    invoke-interface {v0}, Ljava/util/concurrent/ExecutorService;->shutdownNow()Ljava/util/List;

    :cond_12
    iget-object v0, p0, Lcom/thermalzk/ThermalProfiles;->mIconExec:Ljava/util/concurrent/ExecutorService;

    if-eqz v0, :cond_1b

    iget-object v0, p0, Lcom/thermalzk/ThermalProfiles;->mIconExec:Ljava/util/concurrent/ExecutorService;

    invoke-interface {v0}, Ljava/util/concurrent/ExecutorService;->shutdownNow()Ljava/util/List;

    :cond_1b
    iget-object v0, p0, Lcom/thermalzk/ThermalProfiles;->mIconCache:Landroid/util/LruCache;

    invoke-virtual {v0}, Landroid/util/LruCache;->evictAll()V

    return-void
.end method

.method public onOptionsItemSelected(Landroid/view/MenuItem;)Z
    .registers 6

    const/4 v1, 0x1

    invoke-interface {p1}, Landroid/view/MenuItem;->getItemId()I

    move-result v0

    const v2, 0x102002c

    if-ne v0, v2, :cond_e

    invoke-virtual {p0}, Lcom/thermalzk/ThermalProfiles;->finish()V

    :goto_d
    return v1

    :cond_e
    const/4 v2, 0x2

    if-ne v0, v2, :cond_34

    iget-boolean v0, p0, Lcom/thermalzk/ThermalProfiles;->mShowSystem:Z

    if-nez v0, :cond_32

    move v0, v1

    :goto_16
    iput-boolean v0, p0, Lcom/thermalzk/ThermalProfiles;->mShowSystem:Z

    iget-boolean v0, p0, Lcom/thermalzk/ThermalProfiles;->mShowSystem:Z

    invoke-interface {p1, v0}, Landroid/view/MenuItem;->setChecked(Z)Landroid/view/MenuItem;

    iget-object v0, p0, Lcom/thermalzk/ThermalProfiles;->mPrefs:Landroid/content/SharedPreferences;

    invoke-interface {v0}, Landroid/content/SharedPreferences;->edit()Landroid/content/SharedPreferences$Editor;

    move-result-object v0

    const-string v2, "show_system"

    iget-boolean v3, p0, Lcom/thermalzk/ThermalProfiles;->mShowSystem:Z

    invoke-interface {v0, v2, v3}, Landroid/content/SharedPreferences$Editor;->putBoolean(Ljava/lang/String;Z)Landroid/content/SharedPreferences$Editor;

    move-result-object v0

    invoke-interface {v0}, Landroid/content/SharedPreferences$Editor;->apply()V

    invoke-direct {p0}, Lcom/thermalzk/ThermalProfiles;->loadApps()V

    goto :goto_d

    :cond_32
    const/4 v0, 0x0

    goto :goto_16

    :cond_34
    invoke-super {p0, p1}, Landroid/app/Activity;->onOptionsItemSelected(Landroid/view/MenuItem;)Z

    move-result v1

    goto :goto_d
.end method
