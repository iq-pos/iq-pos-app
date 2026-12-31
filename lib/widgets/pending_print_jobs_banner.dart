import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../constants/app_constants.dart';
import '../services/post_payment_receipt_coordinator.dart';

/// Compact warning banner displayed only when ambiguous (`in_progress` after a
/// crash) or exhausted `failed` durable print jobs exist for the current terminal.
/// Completely hidden (`SizedBox.shrink()`) during normal operation.
class PendingPrintJobsBanner extends StatelessWidget {
  const PendingPrintJobsBanner({super.key});

  Future<void> _openDialog(
    BuildContext context,
    List<PendingPrintJobEntry> jobs,
  ) async {
    await showDialog<void>(
      context: context,
      builder: (_) => _PendingPrintJobsDialog(initialJobs: jobs),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<PendingPrintJobEntry>>(
      valueListenable: PostPaymentReceiptCoordinator.instance.attentionJobs,
      builder: (context, jobs, _) {
        if (jobs.isEmpty) return const SizedBox.shrink();
        final count = jobs.length;
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          decoration: const BoxDecoration(
            color: Color(0xFFFFFBEB),
            border: Border(
              bottom: BorderSide(color: Color(0xFFFDE68A), width: 1),
            ),
          ),
          child: Row(
            children: [
              const Icon(
                Icons.print_disabled_rounded,
                size: 18,
                color: Color(0xFFB45309),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  count == 1
                      ? '1 print job needs attention (${jobs.first.displayLabel} • ${jobs.first.orderNumber})'
                      : '$count print jobs need attention after interruption or printer failure.',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: const Color(0xFF92400E),
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
              const SizedBox(width: 12),
              TextButton(
                onPressed: () => _openDialog(context, jobs),
                style: TextButton.styleFrom(
                  backgroundColor: const Color(0xFFF59E0B),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                child: Text(
                  'Review',
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _PendingPrintJobsDialog extends StatelessWidget {
  final List<PendingPrintJobEntry> initialJobs;

  const _PendingPrintJobsDialog({required this.initialJobs});

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480, maxHeight: 460),
        child: ValueListenableBuilder<List<PendingPrintJobEntry>>(
          valueListenable: PostPaymentReceiptCoordinator.instance.attentionJobs,
          builder: (context, liveJobs, _) {
            final jobs = liveJobs.isNotEmpty ? liveJobs : initialJobs;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 18, 12, 14),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.print_rounded,
                        color: Color(0xFFB45309),
                        size: 22,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Pending Prints',
                          style: GoogleFonts.inter(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: AppConstants.posTextDark,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close_rounded, size: 20),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                if (liveJobs.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      'All pending print jobs have been handled.',
                      textAlign: TextAlign.center,
                      style: GoogleFonts.inter(
                        fontSize: 13.5,
                        color: AppConstants.posTextMedium,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  )
                else
                  Flexible(
                    child: ListView.separated(
                      shrinkWrap: true,
                      padding: const EdgeInsets.all(14),
                      itemCount: jobs.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 10),
                      itemBuilder: (_, idx) {
                        final job = jobs[idx];
                        final subtitle = job.isAmbiguous
                            ? 'Interrupted mid-print — verify paper before retrying.'
                            : (job.lastError?.trim().isNotEmpty == true
                                ? job.lastError!
                                : 'Failed after ${job.retryCount} attempt(s).');
                        return Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF9FAFB),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: job.isAmbiguous
                                  ? const Color(0xFFFDE68A)
                                  : AppConstants.posBorderMedium,
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      '${job.displayLabel} • ${job.orderNumber}',
                                      style: GoogleFonts.inter(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w700,
                                        color: AppConstants.posTextDark,
                                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: job.isAmbiguous
                                          ? const Color(0xFFFEF3C7)
                                          : AppConstants.posRedLight,
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                    child: Text(
                                      job.isAmbiguous ? 'Interrupted' : 'Failed',
                                      style: GoogleFonts.inter(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w700,
                                        color: job.isAmbiguous
                                            ? const Color(0xFF92400E)
                                            : AppConstants.posRed,
                                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                subtitle,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.inter(
                                  fontSize: 11.5,
                                  color: AppConstants.posTextMedium,
                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                              const SizedBox(height: 10),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.end,
                                children: [
                                  TextButton(
                                    onPressed: () => PostPaymentReceiptCoordinator
                                        .instance
                                        .dismissAttentionJob(
                                      job,
                                      settleAsPrinted: job.isAmbiguous,
                                    ),
                                    child: Text(
                                      job.isAmbiguous
                                          ? 'Already Printed'
                                          : 'Dismiss',
                                      style: GoogleFonts.inter(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: AppConstants.posTextMedium,
                                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  ElevatedButton(
                                    onPressed: () => PostPaymentReceiptCoordinator
                                        .instance
                                        .retryAttentionJob(job),
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: AppConstants.posGreen,
                                      foregroundColor: Colors.white,
                                      elevation: 0,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 14,
                                        vertical: 8,
                                      ),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                    ),
                                    child: Text(
                                      'Retry',
                                      style: GoogleFonts.inter(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('Close'),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
