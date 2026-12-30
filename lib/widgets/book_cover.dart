import 'package:flutter/material.dart';

import '../models.dart';

class CoverArt extends StatelessWidget {
  final String title;
  final String? imageUrl;
  final double? width;
  final double? height;
  final double radius;
  final double titleSize;

  const CoverArt({super.key, required this.title, this.imageUrl, this.width, this.height, this.radius = 16, this.titleSize = 15});

  @override
  Widget build(BuildContext context) {
    final url = imageUrl ?? '';
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(
        width: width,
        height: height,
        child: url.isEmpty
            ? _Fallback(title: title, titleSize: titleSize)
            : Image.network(
                url,
                fit: BoxFit.cover,
                width: width,
                height: height,
                loadingBuilder: (context, child, progress) => progress == null ? child : _Fallback(title: title, titleSize: titleSize, loading: true),
                errorBuilder: (context, error, stack) => _Fallback(title: title, titleSize: titleSize),
              ),
      ),
    );
  }
}

class _Fallback extends StatelessWidget {
  final String title;
  final double titleSize;
  final bool loading;
  const _Fallback({required this.title, this.titleSize = 15, this.loading = false});

  @override
  Widget build(BuildContext context) {
    const palette = [
      [Color(0xFF4F46E5), Color(0xFF8B5CF6)],
      [Color(0xFF0F766E), Color(0xFF2DD4BF)],
      [Color(0xFF9F1239), Color(0xFFFB7185)],
      [Color(0xFF1D4ED8), Color(0xFF38BDF8)],
      [Color(0xFF9A3412), Color(0xFFF59E0B)],
      [Color(0xFF3730A3), Color(0xFFEC4899)],
    ];
    final pair = palette[title.hashCode.abs() % palette.length];
    final clean = title.trim().isEmpty ? 'Untitled' : title.trim();
    final letter = clean.characters.first.toUpperCase();
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: pair),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned(
            right: -24,
            top: -24,
            child: Container(
              width: 110,
              height: 110,
              decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.white.withValues(alpha: 0.12)),
            ),
          ),
          Positioned(
            left: -30,
            bottom: -36,
            child: Container(
              width: 130,
              height: 130,
              decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.white.withValues(alpha: 0.09)),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  letter,
                  style: TextStyle(color: Colors.white.withValues(alpha: 0.9), fontSize: titleSize * 2.1, fontWeight: FontWeight.w900, height: 1.0),
                ),
                Text(
                  clean,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: Colors.white, fontSize: titleSize, fontWeight: FontWeight.w800, height: 1.15, letterSpacing: -0.2),
                ),
              ],
            ),
          ),
          if (loading)
            Center(
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white.withValues(alpha: 0.8)),
              ),
            ),
        ],
      ),
    );
  }
}

class BookCover extends StatelessWidget {
  final Book book;
  final double? width;
  final double? height;
  final double radius;

  const BookCover({super.key, required this.book, this.width, this.height, this.radius = 16});

  @override
  Widget build(BuildContext context) {
    return CoverArt(title: book.title, imageUrl: book.coverUrl, width: width, height: height, radius: radius);
  }
}
