part of 'reader.dart';

class _ReaderScaffold extends StatefulWidget {
  const _ReaderScaffold({required this.child});

  final Widget child;

  @override
  State<_ReaderScaffold> createState() => _ReaderScaffoldState();
}

class _ReaderScaffoldState extends State<_ReaderScaffold> {
  bool _isOpen = false;
  bool _showPageMargin = false;

  double get bottomBarHeight => kBottomBarHeight + (_showPageMargin ? 56 : 0);

  static const kTopBarHeight = 56.0;

  static const kBottomBarHeight = 120.0;

  bool get isOpen => _isOpen;

  bool get isReversed =>
      context.reader.mode == ReaderMode.galleryRightToLeft ||
      context.reader.mode == ReaderMode.continuousRightToLeft;

  Color? _nightOverlay(BuildContext context) {
    final mode = appdata.settings.getReaderSetting(
      context.reader.cid,
      context.reader.type.sourceKey,
      'readerNightMode',
    );
    if (mode == null || mode == 'none') return null;
    final intensity =
        (appdata.settings.getReaderSetting(
                  context.reader.cid,
                  context.reader.type.sourceKey,
                  'readerNightModeIntensity',
                )
                as num?)
            ?.toDouble()
            .clamp(0.0, 0.8) ??
        0.25;
    final color = switch (mode) {
      'warm' => Colors.orange,
      'red' => Colors.red,
      _ => Colors.black,
    };
    return color.withValues(alpha: intensity);
  }

  int showFloatingButtonValue = 0;

  var lastValue = 0;

  _ReaderGestureDetectorState? _gestureDetectorState;

  void setFloatingButton(int value) {
    lastValue = showFloatingButtonValue;
    if (value == 0) {
      if (showFloatingButtonValue != 0) {
        showFloatingButtonValue = 0;
        update();
      }
    }
    if (value == 1 && showFloatingButtonValue == 0) {
      showFloatingButtonValue = 1;
      update();
    } else if (value == -1 && showFloatingButtonValue == 0) {
      showFloatingButtonValue = -1;
      update();
    }
  }

  _DragListener? _imageFavoriteDragListener;

  void addDragListener() async {
    if (!mounted) return;
    var readerMode = context.reader.mode;

    // 横向阅读的时候, 如果纵向滑就触发收藏, 纵向阅读的时候, 如果横向滑动就触发收藏
    if (appdata.settings['quickCollectImage'] == 'Swipe') {
      if (_imageFavoriteDragListener == null) {
        double distance = 0;
        _imageFavoriteDragListener = _DragListener(
          onMove: (offset) {
            switch (readerMode) {
              case ReaderMode.continuousTopToBottom:
              case ReaderMode.galleryTopToBottom:
                distance += offset.dx;
              case ReaderMode.continuousLeftToRight:
              case ReaderMode.galleryLeftToRight:
              case ReaderMode.galleryRightToLeft:
              case ReaderMode.continuousRightToLeft:
                distance += offset.dy;
            }
          },
          onEnd: () {
            if (distance.abs() > 150) {
              addImageFavorite();
            }
            distance = 0;
          },
        );
      }
      _gestureDetectorState!.addDragListener(_imageFavoriteDragListener!);
    } else if (_imageFavoriteDragListener != null) {
      _gestureDetectorState!.removeDragListener(_imageFavoriteDragListener!);
    }
  }

  @override
  void initState() {
    sliderFocus.canRequestFocus = false;
    sliderFocus.addListener(() {
      if (sliderFocus.hasFocus) {
        sliderFocus.nextFocus();
      }
    });
    super.initState();
    Future.delayed(const Duration(milliseconds: 200), addDragListener);
  }

  @override
  void dispose() {
    sliderFocus.dispose();
    super.dispose();
  }

  void openOrClose() {
    if (!_isOpen) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    } else {
      if (!appdata.settings['showSystemStatusBar']) {
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersive);
      } else {
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      }
    }
    setState(() {
      _isOpen = !_isOpen;
    });
  }

  void update() {
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final isOnChapterCommentsPage = context.reader.isOnChapterCommentsPage;
    final showStatusInfo =
        appdata.settings.getReaderSetting(
          context.reader.cid,
          context.reader.type.sourceKey,
          'enableClockAndBatteryInfoInReader',
        ) ==
        true;
    return Stack(
      children: [
        Positioned.fill(
          child: AbsorbPointer(
            absorbing: context.reader.isPageAnimating,
            child: ColoredBox(
              color: readerBackgroundColor(
                context,
                context.reader.cid,
                context.reader.type.sourceKey,
              ),
              child: widget.child,
            ),
          ),
        ),
        if (_nightOverlay(context) != null)
          Positioned.fill(
            child: IgnorePointer(
              child: ColoredBox(color: _nightOverlay(context)!),
            ),
          ),
        if (appdata.settings['showPageNumberInReader'] == true &&
            !isOnChapterCommentsPage)
          buildPageInfoText(),
        if (showStatusInfo && !isOnChapterCommentsPage) buildStatusInfo(),
        AnimatedPositioned(
          duration: const Duration(milliseconds: 180),
          right: 16,
          bottom: showFloatingButtonValue == 0 ? -58 : 36,
          child: buildEpChangeButton(),
        ),
        AnimatedPositioned(
          duration: const Duration(milliseconds: 180),
          top: _isOpen ? 0 : -(kTopBarHeight + context.padding.top),
          left: 0,
          right: 0,
          height: kTopBarHeight + context.padding.top,
          child: buildTop(),
        ),
        AnimatedPositioned(
          duration: const Duration(milliseconds: 180),
          bottom: _isOpen
              ? 0
              : -(bottomBarHeight + MediaQuery.of(context).padding.bottom),
          left: 0,
          right: 0,
          child: buildBottom(),
        ),
      ],
    );
  }

  Widget buildTop() {
    final epName = context.reader.widget.chapters?.titles.elementAtOrNull(
      context.reader.chapter - 1,
    );

    return _ReaderToolbarSurface(
      child: Container(
        padding: EdgeInsets.only(top: context.padding.top),
        decoration: BoxDecoration(
          color: LiquidGlass.enabledOf(context)
              ? Colors.transparent
              : context.colorScheme.surface.toOpacity(0.92),
          border: LiquidGlass.enabledOf(context)
              ? null
              : Border(
                  bottom: BorderSide(
                    color: Colors.grey.toOpacity(0.5),
                    width: 0.5,
                  ),
                ),
        ),
        child: Padding(
          padding: EdgeInsets.only(
            left: context.padding.left,
            right: context.padding.right,
          ),
          child: Row(
            children: [
              const SizedBox(width: 8),
              BackButton(onPressed: context.reader.exitReader),
              const SizedBox(width: 8),
              Expanded(
                child: epName == null
                    ? Text(
                        context.reader.widget.name.displayText,
                        style: ts.s18,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            context.reader.widget.name.displayText,
                            style: ts.s16,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            epName.displayText,
                            style: ts.s12,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
              ),
              const SizedBox(width: 8),
              if (shouldShowChapterComments())
                Tooltip(
                  message: "Chapter Comments".tl,
                  child: IconButton(
                    icon: const Icon(Icons.comment),
                    onPressed: openChapterComments,
                  ),
                ),
              Tooltip(
                message: "Settings".tl,
                child: IconButton(
                  icon: const Icon(Icons.settings),
                  onPressed: openSetting,
                ),
              ),
              const SizedBox(width: 8),
            ],
          ),
        ),
      ),
    );
  }

  bool isLiked() {
    return ImageFavoriteManager().has(
      context.reader.cid,
      context.reader.type.sourceKey,
      context.reader.eid,
      context.reader.page,
      context.reader.chapter,
    );
  }

  void addImageFavorite() async {
    try {
      String id = context.reader.cid;
      int ep = context.reader.chapter;
      String eid = context.reader.eid;
      String title = context.reader.history!.title;
      String subTitle = context.reader.history!.subtitle;
      int maxPage = context.reader.images!.length;
      int? page = await selectImage();
      if (page == null) return;
      page += 1;
      String sourceKey = context.reader.type.sourceKey;
      String imageKey = context.reader.images![page - 1];
      List<String> tags = context.reader.widget.tags;
      String author = context.reader.widget.author;

      var epName =
          context.reader.widget.chapters?.titles.elementAtOrNull(
            context.reader.chapter - 1,
          ) ??
          "E${context.reader.chapter}";
      var translatedTags = tags.map((e) => e.translateTagsToCN).toList();

      if (isLiked()) {
        if (page == firstPage) {
          showToast(
            message: "The cover cannot be uncollected here".tl,
            context: context,
          );
          return;
        }
        ImageFavoriteManager().deleteImageFavorite([
          ImageFavorite(page, imageKey, null, eid, id, ep, sourceKey, epName),
        ]);
        showToast(
          message: "Uncollected the image".tl,
          context: context,
          seconds: 1,
        );
      } else {
        var imageFavoritesComic =
            ImageFavoriteManager().find(id, sourceKey) ??
            ImageFavoritesComic(
              id,
              [],
              title,
              sourceKey,
              tags,
              translatedTags,
              DateTime.now(),
              author,
              {},
              subTitle,
              maxPage,
            );
        ImageFavorite imageFavorite = ImageFavorite(
          page,
          imageKey,
          null,
          eid,
          id,
          ep,
          sourceKey,
          epName,
        );
        ImageFavoritesEp? imageFavoritesEp = imageFavoritesComic
            .imageFavoritesEp
            .firstWhereOrNull((e) {
              return e.ep == ep;
            });
        if (imageFavoritesEp == null) {
          if (page != firstPage) {
            var copy = imageFavorite.copyWith(
              page: firstPage,
              isAutoFavorite: true,
              imageKey: context.reader.images![0],
            );
            // 不是第一页的话, 自动塞一个封面进去
            imageFavoritesEp = ImageFavoritesEp(
              eid,
              ep,
              [copy, imageFavorite],
              epName,
              maxPage,
            );
          } else {
            imageFavoritesEp = ImageFavoritesEp(
              eid,
              ep,
              [imageFavorite],
              epName,
              maxPage,
            );
          }
          imageFavoritesComic.imageFavoritesEp.add(imageFavoritesEp);
        } else {
          if (imageFavoritesEp.eid != eid) {
            // 空字符串说明是从pica导入的, 那我们就手动刷一遍保证一致
            if (imageFavoritesEp.eid == "") {
              imageFavoritesEp.eid = eid;
            } else {
              // 避免多章节漫画源的章节顺序发生变化, 如果情况比较多, 做一个以eid为准更新ep的功能
              showToast(
                message:
                    "The chapter order of the comic may have changed, temporarily not supported for collection"
                        .tl,
                context: context,
              );
              return;
            }
          }
          imageFavoritesEp.imageFavorites.add(imageFavorite);
        }

        ImageFavoriteManager().addOrUpdateOrDelete(imageFavoritesComic);
        showToast(
          message: "Successfully collected".tl,
          context: context,
          seconds: 1,
        );
      }
      update();
    } catch (e, stackTrace) {
      Log.error("Image Favorite", e, stackTrace);
      if (context.mounted) context.showError(error: e);
    }
  }

  Widget buildBottom() {
    final imageOrderReversed = context.reader.twoPageSpread
        ? context.reader.spreadRightToLeft
        : isReversed;
    // Use maxPage for display (excluding chapter comments page)
    final displayPage = context.reader.page.clamp(1, context.reader.maxPage);
    Widget tool(String label, Widget button) {
      // Keep the whole tile (including its caption) inside the button hit area.
      return SizedBox(
        width: 64,
        height: 60,
        child: Stack(
          fit: StackFit.expand,
          children: [
            IconButtonTheme(
              data: IconButtonThemeData(
                style: IconButton.styleFrom(
                  padding: const EdgeInsets.only(bottom: 16),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
              child: button,
            ),
            IgnorePointer(
              child: Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(3, 0, 3, 4),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      label,
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }

    final buttons = [
      if (context.reader.twoPageSpread)
        tool(
          'Spread'.tl,
          PopupMenuButton<String>(
            key: const Key('reader-spread-options'),
            padding: const EdgeInsets.only(bottom: 16),
            tooltip: 'Spread layout'.tl,
            icon: const Icon(Icons.menu_book_outlined),
            enabled: context.reader.canShiftImages,
            onSelected: (value) {
              if (value == 'pair') {
                openSpreadPairPicker();
                return;
              }
              final reader = context.reader;
              final start = reader.imageLayout.range(reader.page).$1;
              final kind =
                  value == 'alignedPair' &&
                      reader.alignedSpreadPairs.contains(start)
                  ? 'pair'
                  : value;
              reader.setSpreadOverride(kind == 'auto' ? null : kind);
              update();
            },
            itemBuilder: (context) {
              final (start, end) = this.context.reader.imageLayout.range(
                this.context.reader.page,
              );
              return [
                if (this.context.reader.images!.length >= 2)
                  CheckedPopupMenuItem<String>(
                    value: 'pair',
                    checked: this.context.reader.joinedSpreadPairs.contains(
                      start,
                    ),
                    child: Text('Choose two pages for a spread'.tl),
                  ),
                if (end - start == 2) ...[
                  CheckedPopupMenuItem<String>(
                    value: 'alignedPair',
                    checked: this.context.reader.alignedSpreadPairs.contains(
                      start,
                    ),
                    child: Text('Align this spread seam'.tl),
                  ),
                ],
                if (end - start == 1) ...[
                  CheckedPopupMenuItem<String>(
                    value: 'spread',
                    checked: false,
                    child: Text('Show image across both pages'.tl),
                  ),
                  CheckedPopupMenuItem<String>(
                    value: 'page',
                    checked: false,
                    child: Text('Treat image as one page'.tl),
                  ),
                ],
                CheckedPopupMenuItem<String>(
                  value: 'auto',
                  checked: false,
                  child: Text('Reset spread layout'.tl),
                ),
              ];
            },
          ),
        ),
      tool(
        'Margins'.tl,
        IconButton(
          key: const Key('reader-page-margin-toggle'),
          tooltip: 'Page margin'.tl,
          isSelected: _showPageMargin,
          icon: const Icon(Icons.horizontal_distribute),
          onPressed: () => setState(() => _showPageMargin = !_showPageMargin),
        ),
      ),
      if (context.reader.imagesPerPage > 1) ...[
        tool(
          'Prev image'.tl,
          IconButton(
            key: const Key('reader-previous-image'),
            tooltip: 'Previous image'.tl,
            icon: Icon(
              context.reader.mode == ReaderMode.galleryTopToBottom
                  ? Icons.arrow_upward
                  : imageOrderReversed
                  ? Icons.arrow_forward
                  : Icons.arrow_back,
            ),
            onPressed:
                context.reader.canShiftImages &&
                    context.reader.imageLayout.range(context.reader.page).$1 > 0
                ? () => context.reader.shiftImage(-1)
                : null,
          ),
        ),
        tool(
          'Next img'.tl,
          IconButton(
            key: const Key('reader-next-image'),
            tooltip: 'Next image'.tl,
            icon: Icon(
              context.reader.mode == ReaderMode.galleryTopToBottom
                  ? Icons.arrow_downward
                  : imageOrderReversed
                  ? Icons.arrow_back
                  : Icons.arrow_forward,
            ),
            onPressed:
                context.reader.canShiftImages &&
                    context.reader.imageLayout.range(context.reader.page).$1 <
                        context.reader.images!.length - 1
                ? () => context.reader.shiftImage(1)
                : null,
          ),
        ),
      ],
      tool(
        isLiked() ? 'Collected'.tl : 'Collect'.tl,
        Tooltip(
          message: "Collect the image".tl,
          child: IconButton(
            icon: Icon(isLiked() ? Icons.favorite : Icons.favorite_border),
            onPressed: addImageFavorite,
          ),
        ),
      ),
      if (App.isDesktop)
        tool(
          'Full Screen'.tl,
          Tooltip(
            message: "${"Full Screen".tl}(F12)",
            child: IconButton(
              icon: const Icon(Icons.fullscreen),
              onPressed: () {
                context.reader.fullscreen();
              },
            ),
          ),
        ),
      tool(
        'Rotate'.tl,
        IconButton(
          key: const Key('reader-rotation-toggle'),
          tooltip: 'Reading direction'.tl,
          icon: Icon(
            ReaderRotationPreference.pinned == context.reader.rotation.value
                ? Icons.screen_lock_rotation
                : Icons.screen_rotation,
          ),
          onPressed: openRotation,
        ),
      ),
      tool(
        context.reader.autoPageTurningTimer == null
            ? 'Auto turn'.tl
            : 'Stop'.tl,
        Tooltip(
          message: "Auto Page Turning".tl,
          child: IconButton(
            icon: context.reader.autoPageTurningTimer != null
                ? const Icon(Icons.timer)
                : const Icon(Icons.timer_sharp),
            onPressed: () {
              context.reader.autoPageTurning(
                context.reader.cid,
                context.reader.type,
              );
              update();
            },
          ),
        ),
      ),
      if (context.reader.widget.chapters != null)
        tool(
          'Chapters'.tl,
          Tooltip(
            message: "Chapters".tl,
            child: IconButton(
              icon: const Icon(Icons.library_books),
              onPressed: openChapterDrawer,
            ),
          ),
        ),
      tool(
        'Save'.tl,
        Tooltip(
          message: "Save Image".tl,
          child: IconButton(
            icon: const Icon(Icons.download),
            onPressed: saveCurrentImage,
          ),
        ),
      ),
      tool(
        'Share'.tl,
        Tooltip(
          message: "Share".tl,
          child: IconButton(icon: const Icon(Icons.share), onPressed: share),
        ),
      ),
    ];

    Widget child = SizedBox(
      height: bottomBarHeight,
      child: Column(
        children: [
          if (_showPageMargin) buildPageMargin(),
          const SizedBox(height: 8),
          Row(
            children: [
              const SizedBox(width: 8),
              IconButton.filledTonal(
                onPressed: () => !isReversed
                    ? !context.reader.isFirstChapterOfGroup
                          ? context.reader.toPrevChapter()
                          : context.reader.toPage(1)
                    : !context.reader.isLastChapterOfGroup
                    ? context.reader.toNextChapter()
                    : context.reader.toPage(context.reader.maxPage),
                icon: const Icon(Icons.first_page),
              ),
              SizedBox(
                width: 58,
                child: Text(
                  "$displayPage/${context.reader.maxPage}",
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 12),
                ),
              ),
              Expanded(child: buildSlider()),
              IconButton.filledTonal(
                onPressed: () => !isReversed
                    ? !context.reader.isLastChapterOfGroup
                          ? context.reader.toNextChapter()
                          : context.reader.toPage(context.reader.maxPage)
                    : !context.reader.isFirstChapterOfGroup
                    ? context.reader.toPrevChapter()
                    : context.reader.toPage(1),
                icon: const Icon(Icons.last_page),
              ),
              const SizedBox(width: 8),
            ],
          ),
          LayoutBuilder(
            builder: (context, constraints) {
              return SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: ConstrainedBox(
                  constraints: BoxConstraints(minWidth: constraints.maxWidth),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: buttons,
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );

    return _ReaderToolbarSurface(
      child: Container(
        decoration: BoxDecoration(
          color: LiquidGlass.enabledOf(context)
              ? Colors.transparent
              : context.colorScheme.surface.toOpacity(0.92),
          border: isOpen && !LiquidGlass.enabledOf(context)
              ? Border(
                  top: BorderSide(
                    color: Colors.grey.toOpacity(0.5),
                    width: 0.5,
                  ),
                )
              : null,
        ),
        padding: EdgeInsets.only(bottom: context.padding.bottom),
        child: Padding(
          padding: EdgeInsets.only(
            left: context.padding.left,
            right: context.padding.right,
          ),
          child: Material(type: MaterialType.transparency, child: child),
        ),
      ),
    );
  }

  var sliderFocus = FocusNode();

  void setAppearanceSetting(String key, dynamic value) {
    final reader = context.reader;
    if (appdata.settings.isComicSpecificSettingsEnabled(
      reader.cid,
      reader.type.sourceKey,
    )) {
      appdata.settings.setReaderSetting(
        reader.cid,
        reader.type.sourceKey,
        key,
        value,
      );
    } else if (appdata.settings.isDeviceSpecificSettingsEnabled()) {
      appdata.settings.setDeviceReaderSetting(key, value);
    } else {
      appdata.settings[key] = value;
    }
  }

  Widget buildPageMargin() {
    final reader = context.reader;
    final specific = appdata.settings.isComicSpecificSettingsEnabled(
      reader.cid,
      reader.type.sourceKey,
    );
    final enabled =
        appdata.settings.getReaderSetting(
          reader.cid,
          reader.type.sourceKey,
          'readerPageMarginEnabled',
        ) ==
        true;
    return SizedBox(
      key: const Key('reader-page-margin-controls'),
      height: 56,
      child: Row(
        children: [
          const SizedBox(width: 16),
          Tooltip(
            message: 'Page margin'.tl,
            child: Switch(
              value: enabled,
              onChanged: (value) {
                setAppearanceSetting('readerPageMarginEnabled', value);
                reader.update();
                update();
                unawaited(appdata.saveData());
              },
            ),
          ),
          Expanded(
            child: ReaderPageMarginSetting(
              comicId: specific ? reader.cid : null,
              comicSource: specific ? reader.type.sourceKey : null,
              useDeviceSettings:
                  !specific &&
                  appdata.settings.isDeviceSpecificSettingsEnabled(),
              compact: true,
              onChanged: () {
                if (!enabled) {
                  setAppearanceSetting('readerPageMarginEnabled', true);
                }
                reader.update();
                update();
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget buildSlider() {
    // Clamp page to maxPage (excluding chapter comments page)
    final displayPage = context.reader.page.clamp(1, context.reader.maxPage);
    return CustomSlider(
      focusNode: sliderFocus,
      value: displayPage.toDouble(),
      min: 1,
      max: context.reader.maxPage.clamp(displayPage, 1 << 16).toDouble(),
      reversed: isReversed,
      divisions: (context.reader.maxPage - 1).clamp(2, 1 << 16),
      onChanged: (i) {
        // Scrubbing must not queue overlapping positioned-list animations.
        context.reader.toPage(i.round(), animate: false);
      },
    );
  }

  Widget buildPageInfoText() {
    var epName =
        context.reader.widget.chapters?.titles.elementAtOrNull(
          context.reader.chapter - 1,
        ) ??
        "E${context.reader.chapter}";
    epName = epName.displayText;
    if (epName.length > 8) {
      epName = "${epName.substring(0, 8)}...";
    }
    var pageText = "${context.reader.page}/${context.reader.maxPage}";
    var text = context.reader.widget.chapters != null
        ? "$epName : $pageText"
        : pageText;

    return Positioned(
      bottom: 13,
      left: 25,
      child: Stack(
        children: [
          Text(
            text,
            style: TextStyle(
              fontSize: 14,
              foreground: Paint()
                ..style = PaintingStyle.stroke
                ..strokeWidth = 1.4
                ..color = context.colorScheme.onInverseSurface,
            ),
          ),
          Text(text),
        ],
      ),
    );
  }

  Widget buildStatusInfo() {
    return Positioned(
      bottom: 13,
      right: 25,
      child: Row(
        children: [_ClockWidget(), const SizedBox(width: 10), _BatteryWidget()],
      ),
    );
  }

  void openChapterDrawer() {
    _openSideBar(
      context.reader.widget.chapters!.isGrouped
          ? _GroupedChaptersView(context.reader)
          : _ChaptersView(context.reader),
      width: 400,
    );
  }

  void saveCurrentImage() async {
    var result = await selectImageToData();
    if (result == null) {
      return;
    }
    var (imageIndex, data) = result;
    var fileType = detectFileType(data);
    // Save file name: ComicName_EP{chapter}_P{page}.{ext} to avoid conflict.
    // The chapter index of different group is continuous, so we use chapter number is enough.
    var filename =
        "${context.reader.widget.name}_EP${context.reader.chapter}_P${imageIndex + 1}${fileType.ext}";
    saveFile(data: data, filename: filename);
  }

  void share() async {
    var result = await selectImageToData();
    if (result == null) {
      return;
    }
    var (imageIndex, data) = result;
    var fileType = detectFileType(data);
    var filename =
        "${context.reader.widget.name}_EP${context.reader.chapter}_P${imageIndex + 1}${fileType.ext}";
    Share.shareFile(data: data, filename: filename, mime: fileType.mime);
  }

  void openSetting() {
    _openSideBar(
      ReaderSettings(
        comicId: context.reader.cid,
        comicSource: context.reader.type.sourceKey,
        onChanged: (key) {
          if (key == "readerMode") {
            context.reader.mode = ReaderMode.fromKey(
              appdata.settings.getReaderSetting(
                context.reader.cid,
                context.reader.type.sourceKey,
                key,
              ),
            );
          }
          if (key == "enableTurnPageByVolumeKey") {
            if (appdata.settings.getReaderSetting(
              context.reader.cid,
              context.reader.type.sourceKey,
              key,
            )) {
              context.reader.handleVolumeEvent();
            } else {
              context.reader.stopVolumeEvent();
            }
          }
          if (key == "quickCollectImage") {
            addDragListener();
          }
          if (key == ReaderRotationPreference.settingKey) {
            context.reader.setRotation(ReaderRotationPreference.initial);
            update();
          }
          if (key == "showChapterComments" ||
              key == "showChapterCommentsAtEnd") {
            update();
          }
          context.reader.update();
        },
      ),
      width: 400,
    );
  }

  void _openSideBar(Widget widget, {double width = 400}) {
    _gestureDetectorState?.ignoreNextTap();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      showSideBar(
        context,
        widget,
        width: width,
        dismissible: true,
      ).whenComplete(() {
        _gestureDetectorState?.clearIgnoreNextTap();
      });
    });
  }

  void openRotation() {
    final reader = context.reader;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      constraints: const BoxConstraints(maxWidth: 480),
      builder: (sheetContext) => SafeArea(
        top: false,
        child: ListenableBuilder(
          listenable: Listenable.merge([reader.rotation, appdata.settings]),
          builder: (context, _) => ReaderRotationPanel(
            rotation: reader.rotation.value,
            pinned: ReaderRotationPreference.pinned,
            onChanged: reader.setRotation,
            onPinChanged: (pin) {
              unawaited(
                ReaderRotationPreference.pin(
                  pin ? reader.rotation.value : null,
                ),
              );
              update();
            },
            onClose: () => Navigator.of(sheetContext).pop(),
          ),
        ),
      ),
    );
  }

  void openSpreadPairPicker() async {
    final reader = context.reader;
    final chapter = reader.eid;
    final images = reader.images!;
    final start = reader.imageLayout.range(reader.page).$1;
    final glass = LiquidGlass.enabledOf(context);
    final selected = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: glass ? Colors.transparent : null,
      elevation: glass ? 0 : null,
      barrierColor: glass ? Colors.black.withValues(alpha: .22) : null,
      constraints: const BoxConstraints(maxWidth: 520),
      builder: (context) => _SpreadPairPicker(
        initialStart: start,
        imageCount: images.length,
        rightToLeft: reader.spreadRightToLeft,
        imageSizes: reader.spreadImageSizes,
        imageBuilder: (index, onSize) => ComicImage(
          width: double.infinity,
          height: double.infinity,
          image: ReaderImageProvider(
            images[index],
            reader.type.comicSource?.key,
            reader.cid,
            chapter,
            index + 1,
          ),
          fit: BoxFit.contain,
          onImageSize: onSize,
          cacheHeight: (240 * MediaQuery.devicePixelRatioOf(context)).ceil(),
        ),
      ),
    );
    if (!mounted ||
        selected == null ||
        reader.eid != chapter ||
        !identical(reader.images, images)) {
      return;
    }
    reader.setSpreadOverride('pair', firstImage: selected + 1);
    update();
  }

  bool shouldShowChapterComments() {
    // Check if chapters exist
    if (context.reader.widget.chapters == null) return false;

    // Check if setting is enabled
    var showChapterComments = appdata.settings.getReaderSetting(
      context.reader.cid,
      context.reader.type.sourceKey,
      'showChapterComments',
    );
    if (showChapterComments != true) return false;

    // Check if comic source supports chapter comments
    var source = ComicSource.find(context.reader.type.sourceKey);
    if (source == null || source.chapterCommentsLoader == null) return false;

    return true;
  }

  void openChapterComments() {
    var source = ComicSource.find(context.reader.type.sourceKey);
    if (source == null) return;

    var chapters = context.reader.widget.chapters;
    if (chapters == null) return;

    var chapterIndex = context.reader.chapter - 1;
    var epId = chapters.ids.elementAt(chapterIndex);
    var chapterTitle = chapters.titles.elementAt(chapterIndex);

    showSideBar(
      context,
      ChapterCommentsPage(
        comicId: context.reader.cid,
        epId: epId,
        source: source,
        comicTitle: context.reader.widget.name,
        chapterTitle: chapterTitle,
      ),
    );
  }

  Widget buildEpChangeButton() {
    final extraWidth = context.padding.left + context.padding.right;
    if (context.reader.widget.chapters == null) return const SizedBox();
    switch (showFloatingButtonValue) {
      case 0:
        return Container(
          width: 58 + extraWidth,
          height: 58,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.primaryContainer,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Icon(
            lastValue == 1
                ? Icons.arrow_forward_ios
                : Icons.arrow_back_ios_outlined,
            size: 24,
            color: Theme.of(context).colorScheme.onPrimaryContainer,
          ),
        );
      case -1:
      case 1:
        return SizedBox(
          width: 58 + extraWidth,
          height: 58,
          child: Material(
            color: Theme.of(context).colorScheme.primaryContainer,
            borderRadius: BorderRadius.circular(16),
            elevation: 2,
            child: InkWell(
              onTap: () {
                if (showFloatingButtonValue == 1) {
                  context.reader.toNextChapter();
                } else if (showFloatingButtonValue == -1) {
                  context.reader.toPrevChapter();
                }
                setFloatingButton(0);
              },
              borderRadius: BorderRadius.circular(16),
              child: Center(
                child: Icon(
                  _getArrowIcon(isReversed, showFloatingButtonValue),
                  size: 24,
                  color: Theme.of(context).colorScheme.onPrimaryContainer,
                ),
              ),
            ),
          ),
        );
    }
    return const SizedBox();
  }

  IconData _getArrowIcon(bool reversed, int value) {
    if (reversed) {
      return value == 1
          ? Icons.arrow_back_ios_outlined
          : Icons.arrow_forward_ios;
    } else {
      return value == 1
          ? Icons.arrow_forward_ios
          : Icons.arrow_back_ios_outlined;
    }
  }

  /// If there is only one image on screen, return it.
  ///
  /// If there are multiple images on screen,
  /// show an overlay to let the user select an image.
  ///
  /// The return value is the index of the selected image.
  Future<int?> selectImage() async {
    var reader = context.reader;
    var imageViewController = context.reader._imageViewController;

    bool needsSelection = false;
    int? singleImageIndex;

    if (imageViewController is _GalleryModeState) {
      var range = imageViewController.getCurrentPageImageRange();
      if (range != null) {
        var (startIndex, endIndex) = range;
        int actualImageCount = endIndex - startIndex;
        if (actualImageCount == 1) {
          needsSelection = false;
          singleImageIndex = startIndex;
        } else {
          needsSelection = true;
        }
      }
    } else if (imageViewController is _ContinuousModeState) {
      needsSelection = false;
      singleImageIndex = reader.page - 1;
    }

    if (!needsSelection && singleImageIndex != null) {
      return singleImageIndex;
    } else {
      var location = await _showSelectImageOverlay();
      if (location == null) {
        return null;
      }
      var imageKey = imageViewController!.getImageKeyByOffset(location);
      if (imageKey == null) {
        return null;
      }
      return reader.images!.indexOf(imageKey);
    }
  }

  /// Same as [selectImage], but return the image data with its index.
  /// Returns (imageIndex, imageData) or null if cancelled.
  Future<(int, Uint8List)?> selectImageToData() async {
    var i = await selectImage();
    if (i == null) {
      return null;
    }
    var imageKey = context.reader.images![i];
    Uint8List data;
    if (imageKey.startsWith("file://")) {
      data = await File(imageKey.substring(7)).readAsBytes();
    } else {
      final cached = await CacheManager().readCache(
        "$imageKey@${context.reader.type.sourceKey}@${context.reader.cid}@${context.reader.eid}",
      );
      if (cached == null) return null;
      data = cached;
    }
    return (i, data);
  }

  Future<Offset?> _showSelectImageOverlay() {
    if (_isOpen) {
      openOrClose();
    }

    var completer = Completer<Offset?>();

    var overlay = Overlay.of(context);
    OverlayEntry? entry;
    entry = OverlayEntry(
      builder: (context) {
        return Positioned.fill(
          child: _SelectImageOverlayContent(
            onTap: (offset) {
              completer.complete(offset);
              entry!.remove();
            },
            onDispose: () {
              if (!completer.isCompleted) {
                completer.complete(null);
              }
            },
          ),
        );
      },
    );
    overlay.insert(entry);

    return completer.future;
  }
}

class _BatteryWidget extends StatefulWidget {
  @override
  _BatteryWidgetState createState() => _BatteryWidgetState();
}

class _BatteryWidgetState extends State<_BatteryWidget> {
  late Battery _battery;
  late int _batteryLevel = 100;
  Timer? _timer;
  bool _hasBattery = false;
  BatteryState state = BatteryState.unknown;

  @override
  void initState() {
    super.initState();
    _battery = Battery();
    _checkBatteryAvailability();
  }

  void _checkBatteryAvailability() async {
    try {
      _batteryLevel = await _battery.batteryLevel;
      state = await _battery.batteryState;
      if (_batteryLevel > 0 && state != BatteryState.unknown) {
        setState(() {
          _hasBattery = true;
        });
        _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
          _battery.batteryLevel.then((level) {
            if (_batteryLevel != level) {
              setState(() {
                _batteryLevel = level;
              });
            }
          });
        });
      }
    } catch (_) {
      // ignore
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_hasBattery) {
      return const SizedBox.shrink(); //Empty Widget
    }
    return _batteryInfo(_batteryLevel);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Widget _batteryInfo(int batteryLevel) {
    IconData batteryIcon;
    Color batteryColor = context.colorScheme.onSurface;

    if (state == BatteryState.charging) {
      batteryIcon = Icons.battery_charging_full;
    } else if (batteryLevel >= 96) {
      batteryIcon = Icons.battery_full_sharp;
    } else if (batteryLevel >= 84) {
      batteryIcon = Icons.battery_6_bar_sharp;
    } else if (batteryLevel >= 72) {
      batteryIcon = Icons.battery_5_bar_sharp;
    } else if (batteryLevel >= 60) {
      batteryIcon = Icons.battery_4_bar_sharp;
    } else if (batteryLevel >= 48) {
      batteryIcon = Icons.battery_3_bar_sharp;
    } else if (batteryLevel >= 36) {
      batteryIcon = Icons.battery_2_bar_sharp;
    } else if (batteryLevel >= 24) {
      batteryIcon = Icons.battery_1_bar_sharp;
    } else if (batteryLevel >= 12) {
      batteryIcon = Icons.battery_0_bar_sharp;
    } else {
      batteryIcon = Icons.battery_alert_sharp;
      batteryColor = Colors.red;
    }

    return Row(
      children: [
        Icon(
          batteryIcon,
          size: 16,
          color: batteryColor,
          // Stroke
          shadows: List.generate(9, (index) {
            if (index == 4) {
              return null;
            }
            double offsetX = (index % 3 - 1) * 0.8;
            double offsetY = ((index / 3).floor() - 1) * 0.8;
            return Shadow(
              color: context.colorScheme.onInverseSurface,
              offset: Offset(offsetX, offsetY),
            );
          }).whereType<Shadow>().toList(),
        ),
        Stack(
          children: [
            Text(
              '$batteryLevel%',
              style: TextStyle(
                fontSize: 14,
                foreground: Paint()
                  ..style = PaintingStyle.stroke
                  ..strokeWidth = 1.4
                  ..color = context.colorScheme.onInverseSurface,
              ),
            ),
            Text('$batteryLevel%'),
          ],
        ),
      ],
    );
  }
}

class _ClockWidget extends StatefulWidget {
  @override
  _ClockWidgetState createState() => _ClockWidgetState();
}

class _ClockWidgetState extends State<_ClockWidget> {
  late String _currentTime;
  late Timer _timer;

  @override
  void initState() {
    super.initState();
    _currentTime = _getCurrentTime();
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      final time = _getCurrentTime();
      if (_currentTime != time) {
        setState(() {
          _currentTime = time;
        });
      }
    });
  }

  String _getCurrentTime() {
    final now = DateTime.now();
    return "${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}";
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Text(
          _currentTime,
          style: TextStyle(
            fontSize: 14,
            foreground: Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.4
              ..color = context.colorScheme.onInverseSurface,
          ),
        ),
        Text(_currentTime),
      ],
    );
  }
}

class _SelectImageOverlayContent extends StatefulWidget {
  const _SelectImageOverlayContent({
    required this.onTap,
    required this.onDispose,
  });

  final void Function(Offset) onTap;

  final void Function() onDispose;

  @override
  State<_SelectImageOverlayContent> createState() =>
      _SelectImageOverlayContentState();
}

class _SelectImageOverlayContentState
    extends State<_SelectImageOverlayContent> {
  @override
  void dispose() {
    widget.onDispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapUp: (details) {
        widget.onTap(details.globalPosition);
      },
      child: Container(
        color: Colors.black.withAlpha(50),
        child: Align(
          alignment: Alignment(0, -0.8),
          child: Container(
            width: 232,
            height: 42,
            decoration: BoxDecoration(
              color: context.colorScheme.surface,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: context.colorScheme.outlineVariant),
            ),
            child: Row(
              children: [
                const SizedBox(width: 8),
                const Icon(Icons.info_outline),
                const SizedBox(width: 16),
                Text(
                  "Click to select an image".tl,
                  style: TextStyle(
                    fontSize: 16,
                    color: context.colorScheme.onSurface,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ReaderToolbarSurface extends StatelessWidget {
  const _ReaderToolbarSurface({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => LiquidGlass.enabledOf(context)
      ? LiquidGlass(
          borderRadius: BorderRadius.circular(22),
          shadow: false,
          child: child,
        )
      : BlurEffect(child: child);
}
