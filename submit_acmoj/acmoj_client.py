#!/usr/bin/env python3
"""
ACMOJ Client for submitting and checking problem solutions via git repository.
"""

import os
import sys
import requests
import time
import argparse

# Configuration
ACMOJ_API_BASE = "https://acm.sjtu.edu.cn/OnlineJudge"
ACMOJ_TOKEN = os.environ.get('ACMOJ_TOKEN', '')
PROBLEM_ID = os.environ.get('ACMOJ_PROBLEM_ID', '2532')

def submit_solution(repo_url):
    """Submit a git repository URL to ACMOJ"""
    if not ACMOJ_TOKEN:
        print("Error: ACMOJ_TOKEN environment variable not set")
        return None

    url = f"{ACMOJ_API_BASE}/api/problem/{PROBLEM_ID}/submit"
    headers = {
        'Authorization': f'Bearer {ACMOJ_TOKEN}',
        'Content-Type': 'application/json'
    }
    data = {
        'repository_url': repo_url,
        'language': 'verilog'
    }

    try:
        response = requests.post(url, json=data, headers=headers, timeout=30)
        response.raise_for_status()
        result = response.json()
        submission_id = result.get('submission_id')
        print(f"✓ Submission successful!")
        print(f"  Submission ID: {submission_id}")
        return submission_id
    except requests.exceptions.RequestException as e:
        print(f"✗ Submission failed: {e}")
        if hasattr(e, 'response') and e.response is not None:
            print(f"  Response: {e.response.text}")
        return None

def check_status(submission_id):
    """Check the status of a submission"""
    if not ACMOJ_TOKEN:
        print("Error: ACMOJ_TOKEN environment variable not set")
        return None

    url = f"{ACMOJ_API_BASE}/api/submission/{submission_id}"
    headers = {
        'Authorization': f'Bearer {ACMOJ_TOKEN}'
    }

    try:
        response = requests.get(url, headers=headers, timeout=30)
        response.raise_for_status()
        result = response.json()

        status = result.get('status', 'Unknown')
        score = result.get('score', 0)
        message = result.get('message', '')

        print(f"Submission ID: {submission_id}")
        print(f"Status: {status}")
        print(f"Score: {score}")
        if message:
            print(f"Message: {message}")

        return result
    except requests.exceptions.RequestException as e:
        print(f"✗ Failed to check status: {e}")
        if hasattr(e, 'response') and e.response is not None:
            print(f"  Response: {e.response.text}")
        return None

def abort_submission(submission_id):
    """Abort a pending submission"""
    if not ACMOJ_TOKEN:
        print("Error: ACMOJ_TOKEN environment variable not set")
        return False

    url = f"{ACMOJ_API_BASE}/api/submission/{submission_id}/abort"
    headers = {
        'Authorization': f'Bearer {ACMOJ_TOKEN}'
    }

    try:
        response = requests.post(url, headers=headers, timeout=30)
        response.raise_for_status()
        print(f"✓ Submission {submission_id} aborted successfully")
        return True
    except requests.exceptions.RequestException as e:
        print(f"✗ Failed to abort submission: {e}")
        if hasattr(e, 'response') and e.response is not None:
            print(f"  Response: {e.response.text}")
        return False

def main():
    parser = argparse.ArgumentParser(description='ACMOJ Client for problem submission')
    subparsers = parser.add_subparsers(dest='command', help='Commands')

    # Submit command
    submit_parser = subparsers.add_parser('submit', help='Submit a solution')
    submit_parser.add_argument('repo_url', help='Git repository URL')

    # Status command
    status_parser = subparsers.add_parser('status', help='Check submission status')
    status_parser.add_argument('submission_id', help='Submission ID')

    # Abort command
    abort_parser = subparsers.add_parser('abort', help='Abort a pending submission')
    abort_parser.add_argument('submission_id', help='Submission ID')

    args = parser.parse_args()

    if args.command == 'submit':
        submission_id = submit_solution(args.repo_url)
        if submission_id:
            print(f"\nTo check status, run: python3 {sys.argv[0]} status {submission_id}")
    elif args.command == 'status':
        check_status(args.submission_id)
    elif args.command == 'abort':
        abort_submission(args.submission_id)
    else:
        parser.print_help()

if __name__ == '__main__':
    main()
