.class final Lcom/thermalzk/ThermalProfiles$AppAdapter;
.super Landroid/widget/BaseAdapter;


# annotations
.annotation system Ldalvik/annotation/EnclosingClass;
    value = Lcom/thermalzk/ThermalProfiles;
.end annotation

.annotation system Ldalvik/annotation/InnerClass;
    accessFlags = 0x12
    name = "AppAdapter"
.end annotation


# instance fields
.field final synthetic this$0:Lcom/thermalzk/ThermalProfiles;


# direct methods
.method private constructor <init>(Lcom/thermalzk/ThermalProfiles;)V
    .registers 2

    iput-object p1, p0, Lcom/thermalzk/ThermalProfiles$AppAdapter;->this$0:Lcom/thermalzk/ThermalProfiles;

    invoke-direct {p0}, Landroid/widget/BaseAdapter;-><init>()V

    return-void
.end method

.method synthetic constructor <init>(Lcom/thermalzk/ThermalProfiles;Lcom/thermalzk/ThermalProfiles$1;)V
    .registers 3

    invoke-direct {p0, p1}, Lcom/thermalzk/ThermalProfiles$AppAdapter;-><init>(Lcom/thermalzk/ThermalProfiles;)V

    return-void
.end method


# virtual methods
.method public getCount()I
    .registers 2

    iget-object v0, p0, Lcom/thermalzk/ThermalProfiles$AppAdapter;->this$0:Lcom/thermalzk/ThermalProfiles;

    invoke-static {v0}, Lcom/thermalzk/ThermalProfiles;->access$1500(Lcom/thermalzk/ThermalProfiles;)Ljava/util/List;

    move-result-object v0

    invoke-interface {v0}, Ljava/util/List;->size()I

    move-result v0

    return v0
.end method

.method public getItem(I)Lcom/thermalzk/ThermalProfiles$AppItem;
    .registers 3

    iget-object v0, p0, Lcom/thermalzk/ThermalProfiles$AppAdapter;->this$0:Lcom/thermalzk/ThermalProfiles;

    invoke-static {v0}, Lcom/thermalzk/ThermalProfiles;->access$1500(Lcom/thermalzk/ThermalProfiles;)Ljava/util/List;

    move-result-object v0

    invoke-interface {v0, p1}, Ljava/util/List;->get(I)Ljava/lang/Object;

    move-result-object v0

    check-cast v0, Lcom/thermalzk/ThermalProfiles$AppItem;

    return-object v0
.end method

.method public bridge synthetic getItem(I)Ljava/lang/Object;
    .registers 3

    invoke-virtual {p0, p1}, Lcom/thermalzk/ThermalProfiles$AppAdapter;->getItem(I)Lcom/thermalzk/ThermalProfiles$AppItem;

    move-result-object v0

    return-object v0
.end method

.method public getItemId(I)J
    .registers 4

    int-to-long v0, p1

    return-wide v0
.end method

.method public getView(ILandroid/view/View;Landroid/view/ViewGroup;)Landroid/view/View;
    .registers 12

    const/4 v7, 0x0

    const/4 v6, 0x1

    const/4 v5, 0x0

    if-nez p2, :cond_10b

    new-instance v0, Lcom/thermalzk/ThermalProfiles$ViewHolder;

    invoke-direct {v0, v7}, Lcom/thermalzk/ThermalProfiles$ViewHolder;-><init>(Lcom/thermalzk/ThermalProfiles$1;)V

    new-instance p2, Landroid/widget/LinearLayout;

    iget-object v1, p0, Lcom/thermalzk/ThermalProfiles$AppAdapter;->this$0:Lcom/thermalzk/ThermalProfiles;

    invoke-direct {p2, v1}, Landroid/widget/LinearLayout;-><init>(Landroid/content/Context;)V

    invoke-virtual {p2, v5}, Landroid/widget/LinearLayout;->setOrientation(I)V

    const/16 v1, 0x10

    invoke-virtual {p2, v1}, Landroid/widget/LinearLayout;->setGravity(I)V

    iget-object v1, p0, Lcom/thermalzk/ThermalProfiles$AppAdapter;->this$0:Lcom/thermalzk/ThermalProfiles;

    invoke-static {v1}, Lcom/thermalzk/ThermalProfiles;->access$1700(Lcom/thermalzk/ThermalProfiles;)I

    move-result v1

    iget-object v2, p0, Lcom/thermalzk/ThermalProfiles$AppAdapter;->this$0:Lcom/thermalzk/ThermalProfiles;

    invoke-static {v2}, Lcom/thermalzk/ThermalProfiles;->access$1700(Lcom/thermalzk/ThermalProfiles;)I

    move-result v2

    invoke-virtual {p2, v1, v5, v2, v5}, Landroid/widget/LinearLayout;->setPadding(IIII)V

    iget-object v1, p0, Lcom/thermalzk/ThermalProfiles$AppAdapter;->this$0:Lcom/thermalzk/ThermalProfiles;

    invoke-static {v1}, Lcom/thermalzk/ThermalProfiles;->access$1800(Lcom/thermalzk/ThermalProfiles;)I

    move-result v1

    invoke-virtual {p2, v1}, Landroid/widget/LinearLayout;->setMinimumHeight(I)V

    iget-object v1, p0, Lcom/thermalzk/ThermalProfiles$AppAdapter;->this$0:Lcom/thermalzk/ThermalProfiles;

    invoke-static {v1}, Lcom/thermalzk/ThermalProfiles;->access$1900(Lcom/thermalzk/ThermalProfiles;)I

    move-result v1

    if-eqz v1, :cond_42

    iget-object v1, p0, Lcom/thermalzk/ThermalProfiles$AppAdapter;->this$0:Lcom/thermalzk/ThermalProfiles;

    invoke-static {v1}, Lcom/thermalzk/ThermalProfiles;->access$1900(Lcom/thermalzk/ThermalProfiles;)I

    move-result v1

    invoke-virtual {p2, v1}, Landroid/widget/LinearLayout;->setBackgroundResource(I)V

    :cond_42
    new-instance v1, Landroid/widget/ImageView;

    iget-object v2, p0, Lcom/thermalzk/ThermalProfiles$AppAdapter;->this$0:Lcom/thermalzk/ThermalProfiles;

    invoke-direct {v1, v2}, Landroid/widget/ImageView;-><init>(Landroid/content/Context;)V

    iput-object v1, v0, Lcom/thermalzk/ThermalProfiles$ViewHolder;->icon:Landroid/widget/ImageView;

    new-instance v1, Landroid/widget/LinearLayout$LayoutParams;

    iget-object v2, p0, Lcom/thermalzk/ThermalProfiles$AppAdapter;->this$0:Lcom/thermalzk/ThermalProfiles;

    invoke-static {v2}, Lcom/thermalzk/ThermalProfiles;->access$2000(Lcom/thermalzk/ThermalProfiles;)I

    move-result v2

    iget-object v3, p0, Lcom/thermalzk/ThermalProfiles$AppAdapter;->this$0:Lcom/thermalzk/ThermalProfiles;

    invoke-static {v3}, Lcom/thermalzk/ThermalProfiles;->access$2000(Lcom/thermalzk/ThermalProfiles;)I

    move-result v3

    invoke-direct {v1, v2, v3}, Landroid/widget/LinearLayout$LayoutParams;-><init>(II)V

    iget-object v2, p0, Lcom/thermalzk/ThermalProfiles$AppAdapter;->this$0:Lcom/thermalzk/ThermalProfiles;

    invoke-static {v2}, Lcom/thermalzk/ThermalProfiles;->access$1700(Lcom/thermalzk/ThermalProfiles;)I

    move-result v2

    invoke-virtual {v1, v5, v5, v2, v5}, Landroid/widget/LinearLayout$LayoutParams;->setMargins(IIII)V

    iget-object v2, v0, Lcom/thermalzk/ThermalProfiles$ViewHolder;->icon:Landroid/widget/ImageView;

    invoke-virtual {v2, v1}, Landroid/widget/ImageView;->setLayoutParams(Landroid/view/ViewGroup$LayoutParams;)V

    iget-object v1, v0, Lcom/thermalzk/ThermalProfiles$ViewHolder;->icon:Landroid/widget/ImageView;

    sget-object v2, Landroid/widget/ImageView$ScaleType;->FIT_CENTER:Landroid/widget/ImageView$ScaleType;

    invoke-virtual {v1, v2}, Landroid/widget/ImageView;->setScaleType(Landroid/widget/ImageView$ScaleType;)V

    new-instance v1, Landroid/widget/LinearLayout;

    iget-object v2, p0, Lcom/thermalzk/ThermalProfiles$AppAdapter;->this$0:Lcom/thermalzk/ThermalProfiles;

    invoke-direct {v1, v2}, Landroid/widget/LinearLayout;-><init>(Landroid/content/Context;)V

    invoke-virtual {v1, v6}, Landroid/widget/LinearLayout;->setOrientation(I)V

    new-instance v2, Landroid/widget/LinearLayout$LayoutParams;

    const/4 v3, -0x2

    const/high16 v4, 0x3f800000  # 1.0f

    invoke-direct {v2, v5, v3, v4}, Landroid/widget/LinearLayout$LayoutParams;-><init>(IIF)V

    invoke-virtual {v1, v2}, Landroid/widget/LinearLayout;->setLayoutParams(Landroid/view/ViewGroup$LayoutParams;)V

    new-instance v2, Landroid/widget/TextView;

    iget-object v3, p0, Lcom/thermalzk/ThermalProfiles$AppAdapter;->this$0:Lcom/thermalzk/ThermalProfiles;

    invoke-direct {v2, v3}, Landroid/widget/TextView;-><init>(Landroid/content/Context;)V

    iput-object v2, v0, Lcom/thermalzk/ThermalProfiles$ViewHolder;->tvLabel:Landroid/widget/TextView;

    iget-object v2, v0, Lcom/thermalzk/ThermalProfiles$ViewHolder;->tvLabel:Landroid/widget/TextView;

    const/high16 v3, 0x41700000  # 15.0f

    invoke-virtual {v2, v3}, Landroid/widget/TextView;->setTextSize(F)V

    iget-object v2, v0, Lcom/thermalzk/ThermalProfiles$ViewHolder;->tvLabel:Landroid/widget/TextView;

    iget-object v3, p0, Lcom/thermalzk/ThermalProfiles$AppAdapter;->this$0:Lcom/thermalzk/ThermalProfiles;

    invoke-static {v3}, Lcom/thermalzk/ThermalProfiles;->access$2100(Lcom/thermalzk/ThermalProfiles;)I

    move-result v3

    invoke-virtual {v2, v3}, Landroid/widget/TextView;->setTextColor(I)V

    iget-object v2, v0, Lcom/thermalzk/ThermalProfiles$ViewHolder;->tvLabel:Landroid/widget/TextView;

    invoke-virtual {v2, v6}, Landroid/widget/TextView;->setSingleLine(Z)V

    iget-object v2, v0, Lcom/thermalzk/ThermalProfiles$ViewHolder;->tvLabel:Landroid/widget/TextView;

    sget-object v3, Landroid/text/TextUtils$TruncateAt;->END:Landroid/text/TextUtils$TruncateAt;

    invoke-virtual {v2, v3}, Landroid/widget/TextView;->setEllipsize(Landroid/text/TextUtils$TruncateAt;)V

    new-instance v2, Landroid/widget/TextView;

    iget-object v3, p0, Lcom/thermalzk/ThermalProfiles$AppAdapter;->this$0:Lcom/thermalzk/ThermalProfiles;

    invoke-direct {v2, v3}, Landroid/widget/TextView;-><init>(Landroid/content/Context;)V

    iput-object v2, v0, Lcom/thermalzk/ThermalProfiles$ViewHolder;->tvMode:Landroid/widget/TextView;

    iget-object v2, v0, Lcom/thermalzk/ThermalProfiles$ViewHolder;->tvMode:Landroid/widget/TextView;

    const/high16 v3, 0x41500000  # 13.0f

    invoke-virtual {v2, v3}, Landroid/widget/TextView;->setTextSize(F)V

    iget-object v2, v0, Lcom/thermalzk/ThermalProfiles$ViewHolder;->tvMode:Landroid/widget/TextView;

    invoke-virtual {v2, v6}, Landroid/widget/TextView;->setSingleLine(Z)V

    iget-object v2, v0, Lcom/thermalzk/ThermalProfiles$ViewHolder;->tvLabel:Landroid/widget/TextView;

    invoke-virtual {v1, v2}, Landroid/widget/LinearLayout;->addView(Landroid/view/View;)V

    iget-object v2, v0, Lcom/thermalzk/ThermalProfiles$ViewHolder;->tvMode:Landroid/widget/TextView;

    invoke-virtual {v1, v2}, Landroid/widget/LinearLayout;->addView(Landroid/view/View;)V

    iget-object v2, v0, Lcom/thermalzk/ThermalProfiles$ViewHolder;->icon:Landroid/widget/ImageView;

    invoke-virtual {p2, v2}, Landroid/widget/LinearLayout;->addView(Landroid/view/View;)V

    invoke-virtual {p2, v1}, Landroid/widget/LinearLayout;->addView(Landroid/view/View;)V

    invoke-virtual {p2, v0}, Landroid/widget/LinearLayout;->setTag(Ljava/lang/Object;)V

    move-object v1, v0

    :goto_d8
    invoke-virtual {p0, p1}, Lcom/thermalzk/ThermalProfiles$AppAdapter;->getItem(I)Lcom/thermalzk/ThermalProfiles$AppItem;

    move-result-object v2

    iget-object v0, v2, Lcom/thermalzk/ThermalProfiles$AppItem;->pkg:Ljava/lang/String;

    iput-object v0, v1, Lcom/thermalzk/ThermalProfiles$ViewHolder;->boundPkg:Ljava/lang/String;

    iget-object v0, v1, Lcom/thermalzk/ThermalProfiles$ViewHolder;->tvLabel:Landroid/widget/TextView;

    iget-object v3, v2, Lcom/thermalzk/ThermalProfiles$AppItem;->label:Ljava/lang/String;

    invoke-virtual {v0, v3}, Landroid/widget/TextView;->setText(Ljava/lang/CharSequence;)V

    iget-object v0, v1, Lcom/thermalzk/ThermalProfiles$ViewHolder;->tvMode:Landroid/widget/TextView;

    iget-object v3, v2, Lcom/thermalzk/ThermalProfiles$AppItem;->modeLabel:Ljava/lang/String;

    invoke-virtual {v0, v3}, Landroid/widget/TextView;->setText(Ljava/lang/CharSequence;)V

    iget-object v0, v1, Lcom/thermalzk/ThermalProfiles$ViewHolder;->tvMode:Landroid/widget/TextView;

    iget v3, v2, Lcom/thermalzk/ThermalProfiles$AppItem;->modeColor:I

    invoke-virtual {v0, v3}, Landroid/widget/TextView;->setTextColor(I)V

    iget-object v0, p0, Lcom/thermalzk/ThermalProfiles$AppAdapter;->this$0:Lcom/thermalzk/ThermalProfiles;

    invoke-static {v0}, Lcom/thermalzk/ThermalProfiles;->access$2200(Lcom/thermalzk/ThermalProfiles;)Landroid/util/LruCache;

    move-result-object v0

    iget-object v3, v2, Lcom/thermalzk/ThermalProfiles$AppItem;->pkg:Ljava/lang/String;

    invoke-virtual {v0, v3}, Landroid/util/LruCache;->get(Ljava/lang/Object;)Ljava/lang/Object;

    move-result-object v0

    check-cast v0, Landroid/graphics/drawable/Drawable;

    if-eqz v0, :cond_113

    iget-object v1, v1, Lcom/thermalzk/ThermalProfiles$ViewHolder;->icon:Landroid/widget/ImageView;

    invoke-virtual {v1, v0}, Landroid/widget/ImageView;->setImageDrawable(Landroid/graphics/drawable/Drawable;)V

    :goto_10a
    return-object p2

    :cond_10b
    invoke-virtual {p2}, Landroid/view/View;->getTag()Ljava/lang/Object;

    move-result-object v0

    check-cast v0, Lcom/thermalzk/ThermalProfiles$ViewHolder;

    move-object v1, v0

    goto :goto_d8

    :cond_113
    iget-object v0, v1, Lcom/thermalzk/ThermalProfiles$ViewHolder;->icon:Landroid/widget/ImageView;

    invoke-virtual {v0, v7}, Landroid/widget/ImageView;->setImageDrawable(Landroid/graphics/drawable/Drawable;)V

    iget-object v0, p0, Lcom/thermalzk/ThermalProfiles$AppAdapter;->this$0:Lcom/thermalzk/ThermalProfiles;

    invoke-static {v0}, Lcom/thermalzk/ThermalProfiles;->access$2300(Lcom/thermalzk/ThermalProfiles;)Ljava/util/concurrent/ExecutorService;

    move-result-object v0

    new-instance v3, Lcom/thermalzk/ThermalProfiles$IconLoadTask;

    iget-object v4, p0, Lcom/thermalzk/ThermalProfiles$AppAdapter;->this$0:Lcom/thermalzk/ThermalProfiles;

    iget-object v2, v2, Lcom/thermalzk/ThermalProfiles$AppItem;->pkg:Ljava/lang/String;

    invoke-direct {v3, v4, v1, v2}, Lcom/thermalzk/ThermalProfiles$IconLoadTask;-><init>(Lcom/thermalzk/ThermalProfiles;Lcom/thermalzk/ThermalProfiles$ViewHolder;Ljava/lang/String;)V

    invoke-interface {v0, v3}, Ljava/util/concurrent/ExecutorService;->execute(Ljava/lang/Runnable;)V

    goto :goto_10a
.end method
